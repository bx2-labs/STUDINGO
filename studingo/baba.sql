create unique index if not exists education_years_title_unique
  on public.education_years (lower(btrim(title)));

notify pgrst, 'reload schema';
