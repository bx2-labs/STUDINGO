alter table public.profiles
  add column if not exists selected_education_year_id text;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'profiles_selected_education_year_id_fkey'
      and conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
      add constraint profiles_selected_education_year_id_fkey
      foreign key (selected_education_year_id)
      references public.education_years(id)
      on delete set null;
  end if;
end;
$$;

alter table public.education_years
  add column if not exists sort_order integer not null default 0;

alter table public.subjects
  add column if not exists sort_order integer not null default 0;

alter table public.units
  add column if not exists sort_order integer not null default 0;

alter table public.lessons
  add column if not exists sort_order integer not null default 0;

alter table public.exercises
  add column if not exists sort_order integer not null default 0;

create index if not exists idx_profiles_selected_education_year
  on public.profiles(selected_education_year_id);

grant update (selected_education_year_id)
  on public.profiles to authenticated;

notify pgrst, 'reload schema';
