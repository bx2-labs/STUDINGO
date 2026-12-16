
-- Secure RPC: returns ONLY regular admins (excludes all super_admins by user_id and email)
CREATE OR REPLACE FUNCTION public.studingo_list_regular_admins()
RETURNS TABLE (
  user_id uuid,
  name text,
  email text,
  can_create boolean,
  can_edit boolean,
  can_delete boolean,
  granular_permissions jsonb
)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'public', 'auth', 'pg_temp'
AS $$
BEGIN
  IF NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Super admin access required' USING errcode = '42501';
  END IF;

  RETURN QUERY
  SELECT
    p.id AS user_id,
    p.name,
    p.email,
    coalesce(ar.can_create, true) AS can_create,
    coalesce(ar.can_edit, true) AS can_edit,
    coalesce(ar.can_delete, false) AS can_delete,
    coalesce(ar.granular_permissions, '{}'::jsonb) AS granular_permissions
  FROM public.profiles p
  LEFT JOIN public.admin_roles ar ON ar.user_id = p.id
  WHERE p.role = 'admin'
    AND coalesce(ar.is_super_admin, false) = false
    AND NOT EXISTS (
      SELECT 1 FROM public.admin_access_super_admin_emails sa
      WHERE sa.email = lower(btrim(p.email)) AND sa.is_active = true
    );
END;
$$;

REVOKE ALL ON FUNCTION public.studingo_list_regular_admins() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.studingo_list_regular_admins() TO authenticated;
GRANT EXECUTE ON FUNCTION public.studingo_list_regular_admins() TO service_role;

-- Trigger: super_admin publishes directly ('approved'); regular admin always goes to 'pending'
CREATE OR REPLACE FUNCTION public.studingo_enforce_approval_on_write()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'auth', 'pg_temp'
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;

  IF public.is_super_admin() THEN
    IF TG_OP = 'INSERT' OR NEW.approval_status = 'pending' THEN
      NEW.approval_status := 'approved';
    END IF;
  ELSE
    NEW.approval_status := 'pending';
    NEW.submitted_by := auth.uid();
  END IF;

  RETURN NEW;
END;
$$;

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['education_years', 'subjects', 'units', 'lessons', 'exercises']
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_enforce_approval_' || t) THEN
      EXECUTE format(
        'CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.studingo_enforce_approval_on_write()',
        'trg_enforce_approval_' || t, t
      );
    END IF;
  END LOOP;
END $$;
