-- ============================================================================
-- Studingo — Super Admin Access Setup (6 Super Admins)
-- Replace admin1@example.com .. admin6@example.com with real emails before running.
-- ============================================================================

INSERT INTO public.admin_access_super_admin_emails (email, is_active)
VALUES
  ('univtam11info.com', true),
  ('marumary883@gmail.com', true),
  ('066508twisahki@gmail.com', true),
  ('unimalaak@gmail.com', true),
  ('mortadjalegend@gmail.com', true),
  ('lahcendeymoumo@gmail.com', true)
ON CONFLICT (email) DO UPDATE SET is_active = true;

-- Promote existing profiles matching these emails to admin + super_admin
UPDATE public.profiles
SET role = 'admin'
WHERE lower(btrim(email)) IN (
  'admin1@example.com',
  'admin2@example.com',
  'admin3@example.com',
  'admin4@example.com',
  'admin5@example.com',
  'admin6@example.com'
);

INSERT INTO public.admin_roles (user_id, is_super_admin, can_create, can_edit, can_delete)
SELECT id, true, true, true, true
FROM public.profiles
WHERE lower(btrim(email)) IN (
  'admin1@example.com',
  'admin2@example.com',
  'admin3@example.com',
  'admin4@example.com',
  'admin5@example.com',
  'admin6@example.com'
)
ON CONFLICT (user_id) DO UPDATE SET
  is_super_admin = true,
  can_create = true,
  can_edit = true,
  can_delete = true;
