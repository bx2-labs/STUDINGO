-- Run in the Supabase SQL Editor as a project owner.
-- Replace the examples with the administrator email addresses to allowlist.
-- Add more rows as needed; this script never demotes existing administrators.
insert into public.admin_emails (email)
values
  (lower(btrim('admin1@example.com'))),
  (lower(btrim('admin2@example.com')))
on conflict (email) do nothing;

-- Promote matching accounts that already exist and have verified their email.
-- Allowlisted addresses that sign up later are promoted when Supabase confirms them.
update public.profiles p
set role = 'admin'
from auth.users u
where p.id = u.id
  and lower(p.email) in (
    select email from public.admin_emails
  )
  and u.email_confirmed_at is not null
  and p.role <> 'admin';

select a.email,
       coalesce(p.role = 'admin' and u.email_confirmed_at is not null, false) as admin_enabled
from public.admin_emails a
left join auth.users u on lower(u.email) = a.email
left join public.profiles p on p.id = u.id
order by a.email;
