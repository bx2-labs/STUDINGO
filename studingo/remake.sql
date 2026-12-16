-- Repair the auth.users profile trigger without relaxing profiles constraints.
-- Run in the Supabase SQL Editor as the project owner.

create or replace function public.handle_auth_user_profile()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, auth, pg_temp
as $function$
declare
  v_email text;
  is_verified_admin boolean := false;
  v_constraint_name text;
begin
  if to_regclass('public.profiles') is null
     or (
       select count(*)
       from information_schema.columns
       where table_schema = 'public'
         and table_name = 'profiles'
         and column_name in ('id', 'name', 'email', 'role', 'provider')
     ) <> 5 then
    raise warning
      'No profile created for auth user %: public.profiles or a required profile column is missing',
      new.id;
    return new;
  end if;

  v_email := lower(btrim(coalesce(new.email, '')));

  -- profiles.email is NOT NULL; do not manufacture a fake email for phone-only
  -- or otherwise email-less auth users.
  if v_email = '' then
    raise warning 'No profile created for auth user %: auth.users.email is empty', new.id;
    return new;
  end if;

  if new.email_confirmed_at is not null then
    -- The super-admin allowlist is optional across installations.
    if to_regclass('public.admin_emails') is not null
       and exists (
         select 1
         from information_schema.columns
         where table_schema = 'public'
           and table_name = 'admin_emails'
           and column_name = 'email'
       ) then
      execute
        'select exists (select 1 from public.admin_emails where email = $1)'
        into is_verified_admin
        using v_email;
    end if;

    if not is_verified_admin
       and to_regclass('public.admin_access_super_admin_emails') is not null
       and exists (
         select 1
         from information_schema.columns
         where table_schema = 'public'
           and table_name = 'admin_access_super_admin_emails'
           and column_name in ('email', 'is_active')
         group by table_name
         having count(*) = 2
       ) then
      execute
        'select exists (
           select 1
           from public.admin_access_super_admin_emails
           where email = $1 and is_active
         )'
        into is_verified_admin
        using v_email;
    end if;
  end if;

  -- Do not attempt a new insert if this installation has additional mandatory
  -- profile columns without defaults; the trigger cannot infer their values.
  if not exists (
       select 1 from public.profiles where id = new.id
     )
     and exists (
       select 1
       from pg_attribute a
       join pg_class c on c.oid = a.attrelid
       join pg_namespace n on n.oid = c.relnamespace
       left join pg_attrdef d
         on d.adrelid = a.attrelid and d.adnum = a.attnum
       where n.nspname = 'public'
         and c.relname = 'profiles'
         and a.attnum > 0
         and not a.attisdropped
         and a.attnotnull
         and a.attname not in ('id', 'name', 'email', 'role', 'provider')
         and a.attgenerated = ''
         and a.attidentity = ''
         and d.adbin is null
     ) then
    raise warning
      'No profile created for auth user %: public.profiles has an extra NOT NULL column without a default',
      new.id;
    return new;
  end if;

  begin
    insert into public.profiles (id, name, email, role, provider)
    values (
      new.id,
      coalesce(
        nullif(btrim(new.raw_user_meta_data->>'full_name'), ''),
        split_part(v_email, '@', 1)
      ),
      v_email,
      case when is_verified_admin then 'admin' else 'student' end,
      coalesce(
        nullif(new.raw_app_meta_data->>'provider', ''),
        'email'
      )
    )
    on conflict (id) do update
    set email = excluded.email,
        role = case
          when is_verified_admin then 'admin'
          else public.profiles.role
        end;
  exception
    when unique_violation then
      get stacked diagnostics v_constraint_name = constraint_name;

      -- A different auth user already owns this unique profile email. Never
      -- reassign that profile's id; allow auth.users to save and log the issue.
      if v_constraint_name = 'profiles_email_key' then
        raise warning
          'Profile not created/updated for auth user %: email % is already used by another profile',
          new.id, v_email;
        return new;
      end if;

      raise;
  end;

  return new;
end;
$function$;

-- Reinstall exactly the intended trigger so its events and function are known.
drop trigger if exists on_auth_user_profile_created on auth.users;
create trigger on_auth_user_profile_created
after insert or update of email, email_confirmed_at on auth.users
for each row
execute function public.handle_auth_user_profile();

revoke all on function public.handle_auth_user_profile()
  from public, anon, authenticated;
