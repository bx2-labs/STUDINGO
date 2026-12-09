-- Incremental patch for an existing Studingo Supabase database.
-- Run this instead of re-running the complete schema for profile/admin changes.

alter table public.profiles
  add column if not exists name_changed_at timestamptz;

create table if not exists public.admin_emails (
  email text primary key check (email = lower(btrim(email)) and email <> ''),
  created_at timestamptz not null default now()
);
alter table public.admin_emails enable row level security;
revoke all on public.admin_emails from public, anon, authenticated;

-- Keep the configured primary administrator and every current administrator.
insert into public.admin_emails (email)
values ('univtam11info@gmail.com')
on conflict (email) do nothing;

insert into public.admin_emails (email)
select lower(p.email)
from public.profiles p
where p.role = 'admin'
on conflict (email) do nothing;

create or replace function public.handle_auth_user_profile()
returns trigger
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  is_verified_admin boolean;
begin
  is_verified_admin :=
    exists (
      select 1
      from public.admin_emails
      where email = lower(coalesce(new.email, ''))
    )
    and new.email_confirmed_at is not null;

  insert into public.profiles (id, name, email, role, provider)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', split_part(coalesce(new.email, ''), '@', 1)),
    lower(new.email),
    case when is_verified_admin then 'admin' else 'student' end,
    coalesce(new.raw_app_meta_data->>'provider', 'email')
  )
  on conflict (id) do update
  set email = excluded.email,
      role = case when is_verified_admin then 'admin' else public.profiles.role end;

  return new;
end;
$$;

-- Promote allowlisted accounts that already exist and are verified; never demote others.
update public.profiles p
set role = 'admin'
from auth.users u
where p.id = u.id
  and exists (select 1 from public.admin_emails a where a.email = lower(p.email))
  and u.email_confirmed_at is not null
  and p.role <> 'admin';

create or replace view public.leaderboard_profiles as
select id, name, selected_subject_ids, streak, xp, avatar
from public.profiles;
grant select on public.leaderboard_profiles to authenticated;

create or replace function public.studingo_update_profile_name(p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_current_name text;
  v_name text;
  v_name_changed_at timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 60 then
    raise exception 'Name must contain between 2 and 60 characters';
  end if;

  select name, name_changed_at into v_current_name, v_name_changed_at
  from public.profiles
  where id = auth.uid()
  for update;
  if not found then
    raise exception 'Profile not found';
  end if;
  if btrim(p_name) = v_current_name then
    raise exception 'New name must be different from the current name';
  end if;
  if v_name_changed_at is not null and v_name_changed_at > now() - interval '720 hours' then
    raise exception 'Name can only be changed once every 30 days';
  end if;

  update public.profiles
  set name = btrim(p_name),
      name_changed_at = now()
  where id = auth.uid()
  returning name, name_changed_at into v_name, v_name_changed_at;

  return jsonb_build_object(
    'name', v_name,
    'name_changed_at', v_name_changed_at,
    'next_name_change_at', v_name_changed_at + interval '720 hours'
  );
end;
$$;

revoke all on function public.studingo_update_profile_name(text) from public, anon;
grant execute on function public.studingo_update_profile_name(text) to authenticated;

-- Prevent bypassing the 30-day name-change limit through direct table updates.
revoke update on public.profiles from public, anon, authenticated;
grant update (daily_goal_minutes, selected_subject_ids, avatar)
  on public.profiles to authenticated;
