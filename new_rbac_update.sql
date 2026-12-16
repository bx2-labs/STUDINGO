-- ============================================================================
-- Studingo — Complete Additive RBAC & Pending Approval Workflow Update
-- Compatible with live_schema.sql (Zero DROP / Zero TRUNCATE / Additive Only)
-- ============================================================================

-- 1. Super Admin allowlist table (already recognized by handle_auth_user_profile() in live_schema.sql)
CREATE TABLE IF NOT EXISTS public.admin_access_super_admin_emails (
  email text PRIMARY KEY,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT admin_access_super_admin_emails_check CHECK (email = lower(btrim(email)) AND email <> '')
);

ALTER TABLE public.admin_access_super_admin_emails ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.admin_access_super_admin_emails FROM anon, authenticated;
GRANT ALL ON TABLE public.admin_access_super_admin_emails TO service_role;

-- 2. Granular Admin Permissions table
CREATE TABLE IF NOT EXISTS public.admin_roles (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  is_super_admin boolean NOT NULL DEFAULT false,
  can_create boolean NOT NULL DEFAULT true,
  can_edit boolean NOT NULL DEFAULT true,
  can_delete boolean NOT NULL DEFAULT false,
  allowed_year_ids text[] NOT NULL DEFAULT '{}',
  allowed_subject_ids text[] NOT NULL DEFAULT '{}',
  allowed_unit_ids text[] NOT NULL DEFAULT '{}',
  allowed_lesson_ids text[] NOT NULL DEFAULT '{}',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.admin_roles ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_admin_roles_updated_at') THEN
    CREATE TRIGGER trg_admin_roles_updated_at
    BEFORE UPDATE ON public.admin_roles
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
  END IF;
END $$;

-- 3. Helper function: is_super_admin()
CREATE OR REPLACE FUNCTION public.is_super_admin() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public', 'auth', 'pg_temp'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND ar.is_super_admin = true
  )
  OR EXISTS (
    SELECT 1 FROM public.profiles p
    JOIN public.admin_access_super_admin_emails sa ON sa.email = lower(btrim(p.email))
    WHERE p.id = auth.uid() AND sa.is_active = true
  );
$$;

REVOKE ALL ON FUNCTION public.is_super_admin() FROM PUBLIC;
GRANT ALL ON FUNCTION public.is_super_admin() TO authenticated;
GRANT ALL ON FUNCTION public.is_super_admin() TO service_role;

-- 4. Additive approval_status & submitted_by columns
ALTER TABLE public.education_years
  ADD COLUMN IF NOT EXISTS approval_status text NOT NULL DEFAULT 'approved' CHECK (approval_status IN ('pending', 'approved', 'rejected')),
  ADD COLUMN IF NOT EXISTS submitted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE public.subjects
  ADD COLUMN IF NOT EXISTS approval_status text NOT NULL DEFAULT 'approved' CHECK (approval_status IN ('pending', 'approved', 'rejected')),
  ADD COLUMN IF NOT EXISTS submitted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE public.units
  ADD COLUMN IF NOT EXISTS approval_status text NOT NULL DEFAULT 'approved' CHECK (approval_status IN ('pending', 'approved', 'rejected')),
  ADD COLUMN IF NOT EXISTS submitted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE public.lessons
  ADD COLUMN IF NOT EXISTS approval_status text NOT NULL DEFAULT 'approved' CHECK (approval_status IN ('pending', 'approved', 'rejected')),
  ADD COLUMN IF NOT EXISTS submitted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE public.exercises
  ADD COLUMN IF NOT EXISTS approval_status text NOT NULL DEFAULT 'approved' CHECK (approval_status IN ('pending', 'approved', 'rejected')),
  ADD COLUMN IF NOT EXISTS submitted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL;

-- 5. RLS Policies for admin_roles (Super Admins cannot view/modify/delete other Super Admins)
CREATE POLICY "Admins read own role or super_admin reads non-super" ON public.admin_roles
  FOR SELECT TO authenticated
  USING (auth.uid() = user_id OR (public.is_super_admin() AND is_super_admin = false));

CREATE POLICY "Super_admin inserts non-super admin_roles" ON public.admin_roles
  FOR INSERT TO authenticated
  WITH CHECK (public.is_super_admin() AND is_super_admin = false);

CREATE POLICY "Super_admin updates non-super admin_roles" ON public.admin_roles
  FOR UPDATE TO authenticated
  USING (public.is_super_admin() AND is_super_admin = false)
  WITH CHECK (public.is_super_admin() AND is_super_admin = false);

CREATE POLICY "Super_admin deletes non-super admin_roles" ON public.admin_roles
  FOR DELETE TO authenticated
  USING (public.is_super_admin() AND is_super_admin = false);

-- 6. Restrictive RLS Policies for Pending Content (Students only see approved; Admins see approved or own pending)
CREATE POLICY "Restrict pending education_years" ON public.education_years AS RESTRICTIVE
  FOR SELECT TO authenticated
  USING (approval_status = 'approved' OR public.is_super_admin() OR (public.is_admin() AND submitted_by = auth.uid()));

CREATE POLICY "Restrict pending subjects" ON public.subjects AS RESTRICTIVE
  FOR SELECT TO authenticated
  USING (approval_status = 'approved' OR public.is_super_admin() OR (public.is_admin() AND submitted_by = auth.uid()));

CREATE POLICY "Restrict pending units" ON public.units AS RESTRICTIVE
  FOR SELECT TO authenticated
  USING (approval_status = 'approved' OR public.is_super_admin() OR (public.is_admin() AND submitted_by = auth.uid()));

CREATE POLICY "Restrict pending lessons" ON public.lessons AS RESTRICTIVE
  FOR SELECT TO authenticated
  USING (approval_status = 'approved' OR public.is_super_admin() OR (public.is_admin() AND submitted_by = auth.uid()));

CREATE POLICY "Restrict pending exercises" ON public.exercises AS RESTRICTIVE
  FOR SELECT TO authenticated
  USING (approval_status = 'approved' OR public.is_super_admin() OR (public.is_admin() AND submitted_by = auth.uid()));

-- 7. Restrictive RLS Policies for Admin Scope & Pending Enforcement on Write
CREATE POLICY "Enforce scope on education_years write" ON public.education_years AS RESTRICTIVE
  FOR ALL TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_edit OR ar.can_delete) AND id = ANY(ar.allowed_year_ids)
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_create OR ar.can_edit) AND id = ANY(ar.allowed_year_ids)
  )));

CREATE POLICY "Enforce scope on subjects write" ON public.subjects AS RESTRICTIVE
  FOR ALL TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_edit OR ar.can_delete) AND id = ANY(ar.allowed_subject_ids)
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_create OR ar.can_edit) AND id = ANY(ar.allowed_subject_ids)
  )));

CREATE POLICY "Enforce scope on units write" ON public.units AS RESTRICTIVE
  FOR ALL TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_edit OR ar.can_delete) AND (id = ANY(ar.allowed_unit_ids) OR subject_id = ANY(ar.allowed_subject_ids))
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_create OR ar.can_edit) AND (id = ANY(ar.allowed_unit_ids) OR subject_id = ANY(ar.allowed_subject_ids))
  )));

CREATE POLICY "Enforce scope on lessons write" ON public.lessons AS RESTRICTIVE
  FOR ALL TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_edit OR ar.can_delete) AND (id = ANY(ar.allowed_lesson_ids) OR unit_id = ANY(ar.allowed_unit_ids))
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_create OR ar.can_edit) AND (id = ANY(ar.allowed_lesson_ids) OR unit_id = ANY(ar.allowed_unit_ids))
  )));

CREATE POLICY "Enforce scope on exercises write" ON public.exercises AS RESTRICTIVE
  FOR ALL TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_edit OR ar.can_delete) AND lesson_id = ANY(ar.allowed_lesson_ids)
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar
    WHERE ar.user_id = auth.uid() AND (ar.can_create OR ar.can_edit) AND lesson_id = ANY(ar.allowed_lesson_ids)
  )));

-- 8. Grants
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.admin_roles TO authenticated;
GRANT ALL ON TABLE public.admin_roles TO service_role;
