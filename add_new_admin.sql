-- ============================================================================
-- Studingo — Add a Regular Admin by Email (Non-Super Admin)
-- Replace 'partner@example.com' with the new admin's email and run in SQL Editor.
-- ============================================================================

UPDATE public.profiles
SET role = 'admin'
WHERE lower(btrim(email)) = lower(btrim('partner@example.com'));

INSERT INTO public.admin_roles (user_id, is_super_admin, can_create, can_edit, can_delete)
SELECT id, false, true, true, false
FROM public.profiles
WHERE lower(btrim(email)) = lower(btrim('partner@example.com'))
ON CONFLICT (user_id) DO UPDATE SET
  is_super_admin = false;
