-- ============================================================================
-- Studingo — Fix Student Visibility (Restrictive Write Policies Must Not Block SELECT)
-- ============================================================================

-- 1. Remove the 5 FOR ALL restrictive policies that accidentally blocked student SELECTs
DROP POLICY IF EXISTS "Enforce scope on education_years write" ON public.education_years;
DROP POLICY IF EXISTS "Enforce scope on subjects write" ON public.subjects;
DROP POLICY IF EXISTS "Enforce scope on units write" ON public.units;
DROP POLICY IF EXISTS "Enforce scope on lessons write" ON public.lessons;
DROP POLICY IF EXISTS "Enforce scope on exercises write" ON public.exercises;

-- 2. Re-create them strictly for INSERT / UPDATE / DELETE (never SELECT)
CREATE POLICY "Enforce scope on education_years insert" ON public.education_years AS RESTRICTIVE
  FOR INSERT TO authenticated
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_create
  )));

CREATE POLICY "Enforce scope on education_years update" ON public.education_years AS RESTRICTIVE
  FOR UPDATE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND id = ANY(ar.allowed_year_ids)
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND id = ANY(ar.allowed_year_ids)
  )));

CREATE POLICY "Enforce scope on education_years delete" ON public.education_years AS RESTRICTIVE
  FOR DELETE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_delete AND id = ANY(ar.allowed_year_ids)
  ));

CREATE POLICY "Enforce scope on subjects insert" ON public.subjects AS RESTRICTIVE
  FOR INSERT TO authenticated
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_create
  )));

CREATE POLICY "Enforce scope on subjects update" ON public.subjects AS RESTRICTIVE
  FOR UPDATE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND id = ANY(ar.allowed_subject_ids)
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND id = ANY(ar.allowed_subject_ids)
  )));

CREATE POLICY "Enforce scope on subjects delete" ON public.subjects AS RESTRICTIVE
  FOR DELETE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_delete AND id = ANY(ar.allowed_subject_ids)
  ));

CREATE POLICY "Enforce scope on units insert" ON public.units AS RESTRICTIVE
  FOR INSERT TO authenticated
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_create
  )));

CREATE POLICY "Enforce scope on units update" ON public.units AS RESTRICTIVE
  FOR UPDATE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND (id = ANY(ar.allowed_unit_ids) OR subject_id = ANY(ar.allowed_subject_ids))
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND (id = ANY(ar.allowed_unit_ids) OR subject_id = ANY(ar.allowed_subject_ids))
  )));

CREATE POLICY "Enforce scope on units delete" ON public.units AS RESTRICTIVE
  FOR DELETE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_delete AND (id = ANY(ar.allowed_unit_ids) OR subject_id = ANY(ar.allowed_subject_ids))
  ));

CREATE POLICY "Enforce scope on lessons insert" ON public.lessons AS RESTRICTIVE
  FOR INSERT TO authenticated
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_create
  )));

CREATE POLICY "Enforce scope on lessons update" ON public.lessons AS RESTRICTIVE
  FOR UPDATE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND (id = ANY(ar.allowed_lesson_ids) OR unit_id = ANY(ar.allowed_unit_ids))
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND (id = ANY(ar.allowed_lesson_ids) OR unit_id = ANY(ar.allowed_unit_ids))
  )));

CREATE POLICY "Enforce scope on lessons delete" ON public.lessons AS RESTRICTIVE
  FOR DELETE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_delete AND (id = ANY(ar.allowed_lesson_ids) OR unit_id = ANY(ar.allowed_unit_ids))
  ));

CREATE POLICY "Enforce scope on exercises insert" ON public.exercises AS RESTRICTIVE
  FOR INSERT TO authenticated
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_create
  )));

CREATE POLICY "Enforce scope on exercises update" ON public.exercises AS RESTRICTIVE
  FOR UPDATE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND lesson_id = ANY(ar.allowed_lesson_ids)
  ))
  WITH CHECK (public.is_super_admin() OR (approval_status = 'pending' AND EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_edit AND lesson_id = ANY(ar.allowed_lesson_ids)
  )));

CREATE POLICY "Enforce scope on exercises delete" ON public.exercises AS RESTRICTIVE
  FOR DELETE TO authenticated
  USING (public.is_super_admin() OR EXISTS (
    SELECT 1 FROM public.admin_roles ar WHERE ar.user_id = auth.uid() AND ar.can_delete AND lesson_id = ANY(ar.allowed_lesson_ids)
  ));
