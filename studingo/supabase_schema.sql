-- Studingo Supabase schema. Run this file in the Supabase SQL Editor.

create extension if not exists "pgcrypto";

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null default 'طالب جديد',
  email text unique not null,
  role text not null default 'student' check (role in ('student', 'admin')),
  provider text not null default 'email',
  daily_goal_minutes integer not null default 10 check (daily_goal_minutes in (5, 10, 15, 20)),
  selected_subject_ids text[] not null default '{}',
  streak integer not null default 1 check (streak >= 0),
  xp integer not null default 0 check (xp >= 0),
  diamonds integer not null default 50 check (diamonds >= 0),
  hearts integer not null default 5 check (hearts >= 0),
  max_hearts integer not null default 5 check (max_hearts > 0),
  daily_challenges_done integer not null default 0 check (daily_challenges_done >= 0),
  last_active_date date not null default current_date,
  avatar text,
  name_changed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.profiles add column if not exists avatar text;
alter table public.profiles add column if not exists diamonds integer not null default 50;
alter table public.profiles add column if not exists daily_challenges_done integer not null default 0;
alter table public.profiles add column if not exists last_active_date date not null default current_date;
alter table public.profiles add column if not exists name_changed_at timestamptz;

create table if not exists public.admin_emails (
  email text primary key check (email = lower(btrim(email)) and email <> ''),
  created_at timestamptz not null default now()
);
alter table public.admin_emails enable row level security;
revoke all on public.admin_emails from public, anon, authenticated;

insert into public.admin_emails (email)
values ('univtam11info@gmail.com')
on conflict (email) do nothing;

insert into public.admin_emails (email)
select lower(u.email)
from auth.users u
join public.profiles p on p.id = u.id
where p.role = 'admin' and u.email_confirmed_at is not null
on conflict (email) do nothing;

create table if not exists public.subjects (
  id text primary key,
  title text not null,
  description text not null default '',
  status text not null default 'draft' check (status in ('draft', 'published')),
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.units (
  id text primary key,
  subject_id text not null references public.subjects(id) on delete cascade,
  title text not null,
  subtitle text not null default '',
  status text not null default 'draft' check (status in ('draft', 'published')),
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.lessons (
  id text primary key,
  unit_id text not null references public.units(id) on delete cascade,
  title text not null,
  status text not null default 'draft' check (status in ('draft', 'published')),
  sort_order integer not null default 0,
  reward_diamonds integer not null default 10,
  created_at timestamptz not null default now()
);

create table if not exists public.exercises (
  id text primary key,
  lesson_id text not null references public.lessons(id) on delete cascade,
  type text not null check (type in ('mcq', 'true_false', 'order', 'match', 'text')),
  prompt text not null,
  code_lang text not null default 'none',
  code_snippet text not null default '',
  choices jsonb not null default '[]'::jsonb,
  correct_answer text not null,
  explanation text not null default '',
  correct_message text not null default '',
  wrong_explanation text not null default '',
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

alter table public.exercises
  add column if not exists correct_message text not null default '',
  add column if not exists wrong_explanation text not null default '';

update public.exercises
set wrong_explanation = explanation
where wrong_explanation = '' and explanation <> '';

create table if not exists public.user_progress (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  lesson_id text not null references public.lessons(id) on delete cascade,
  completed boolean not null default false,
  score integer not null default 0,
  attempts integer not null default 0,
  completed_at timestamptz,
  unique (user_id, lesson_id)
);

create table if not exists public.popups (
  id text primary key,
  title text not null,
  body text not null,
  is_active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.popup_reads (
  user_id uuid not null references public.profiles(id) on delete cascade,
  popup_id text not null references public.popups(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (user_id, popup_id)
);

create table if not exists public.app_settings (
  id text primary key check (id = 'global'),
  daily_challenge_limit integer not null default 5 check (daily_challenge_limit between 1 and 50)
);

alter table public.popup_reads drop constraint if exists popup_reads_popup_id_fkey;
alter table public.popups alter column id drop default;
alter table public.popups alter column id type text using id::text;
alter table public.popup_reads alter column popup_id type text using popup_id::text;
alter table public.popup_reads
  add constraint popup_reads_popup_id_fkey
  foreign key (popup_id) references public.popups(id) on delete cascade;

create or replace view public.leaderboard_profiles as
select id, name, selected_subject_ids, streak, xp, avatar
from public.profiles;

create or replace view public.exercise_questions as
select e.id, e.lesson_id, e.type, e.prompt, e.code_lang, e.code_snippet, e.choices, e.explanation, e.sort_order,
       e.correct_message, e.wrong_explanation
from public.exercises e
join public.lessons l on l.id = e.lesson_id
join public.units u on u.id = l.unit_id
join public.subjects s on s.id = u.subject_id
where l.status = 'published' and u.status = 'published' and s.status = 'published';

insert into public.app_settings (id, daily_challenge_limit)
values ('global', 5)
on conflict (id) do nothing;

create index if not exists idx_profiles_xp on public.profiles(xp desc);
create index if not exists idx_units_subject on public.units(subject_id);
create index if not exists idx_lessons_unit on public.lessons(unit_id);
create index if not exists idx_exercises_lesson on public.exercises(lesson_id);
create index if not exists idx_progress_user on public.user_progress(user_id);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists trg_profiles_updated_at on public.profiles;
create trigger trg_profiles_updated_at
before update on public.profiles
for each row execute function public.set_updated_at();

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

drop trigger if exists on_auth_user_created on auth.users;
drop function if exists public.handle_new_user();
drop trigger if exists on_auth_user_profile_created on auth.users;
create trigger on_auth_user_profile_created
after insert or update of email, email_confirmed_at on auth.users
for each row execute function public.handle_auth_user_profile();

-- Promote allowlisted accounts that were already registered and verified.
update public.profiles p
set role = 'admin'
from auth.users u
where p.id = u.id
  and exists (select 1 from public.admin_emails a where a.email = lower(p.email))
  and u.email_confirmed_at is not null
  and p.role <> 'admin';

create or replace function public.is_admin()
returns boolean
language sql
security definer
stable
set search_path = public, auth, pg_temp
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;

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

create or replace function public.studingo_check_answer(p_lesson_id text, p_exercise_id text, p_answer text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_correct_answer text;
  v_submitted_answer text;
  v_choices jsonb;
  v_correct_message text;
  v_wrong_explanation text;
  v_explanation text;
  v_choice_index integer;
  v_is_correct boolean;
  v_xp integer;
  v_hearts integer;
  v_limit integer;
  v_done integer;
  v_last_active date;
  v_attempt jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select hearts into v_hearts
  from public.profiles
  where id = auth.uid()
  for update;
  if not found then
    raise exception 'Profile not found';
  end if;
  if v_hearts <= 0 then
    raise exception 'No hearts remaining';
  end if;

  select daily_challenge_limit into v_limit
  from public.app_settings
  where id = 'global';
  v_limit := coalesce(v_limit, 5);
  select daily_challenges_done, last_active_date
  into v_done, v_last_active
  from public.profiles
  where id = auth.uid();
  if v_last_active = current_date and v_done >= v_limit then
    raise exception 'Daily challenge limit reached';
  end if;

  select e.correct_answer, e.choices, e.correct_message, e.wrong_explanation, e.explanation
  into v_correct_answer, v_choices, v_correct_message, v_wrong_explanation, v_explanation
  from public.exercises e
  join public.lessons l on l.id = e.lesson_id
  join public.units u on u.id = l.unit_id
  join public.subjects s on s.id = u.subject_id
  where e.id = p_exercise_id
    and e.lesson_id = p_lesson_id
    and ((l.status = 'published' and u.status = 'published' and s.status = 'published') or public.is_admin());
  if not found then
    raise exception 'Exercise not found';
  end if;

  v_choice_index := null;
  if btrim(v_correct_answer) ~ '^[0-9]{1,6}$' then
    v_choice_index := btrim(v_correct_answer)::integer;
  elsif btrim(v_correct_answer) in ('أ', 'ب', 'ج', 'د') then
    v_choice_index := case btrim(v_correct_answer)
      when 'أ' then 0
      when 'ب' then 1
      when 'ج' then 2
      when 'د' then 3
    end;
  end if;
  if v_choice_index between 0 and jsonb_array_length(coalesce(v_choices, '[]'::jsonb)) - 1 then
    v_correct_answer := v_choices ->> v_choice_index;
  end if;

  v_submitted_answer := coalesce(p_answer, '');
  v_choice_index := null;
  if btrim(v_submitted_answer) ~ '^[0-9]{1,6}$' then
    v_choice_index := btrim(v_submitted_answer)::integer;
  elsif btrim(v_submitted_answer) in ('أ', 'ب', 'ج', 'د') then
    v_choice_index := case btrim(v_submitted_answer)
      when 'أ' then 0
      when 'ب' then 1
      when 'ج' then 2
      when 'د' then 3
    end;
  end if;
  if v_choice_index between 0 and jsonb_array_length(coalesce(v_choices, '[]'::jsonb)) - 1 then
    v_submitted_answer := v_choices ->> v_choice_index;
  end if;

  v_is_correct := lower(trim(v_submitted_answer)) = lower(trim(v_correct_answer));
  update public.profiles
  set xp = xp + case when v_is_correct then 10 else 0 end,
      hearts = greatest(0, hearts - case when v_is_correct then 0 else 1 end)
  where id = auth.uid()
  returning xp, hearts into v_xp, v_hearts;

  v_attempt := jsonb_build_object(
    'lessonId', p_lesson_id,
    'exerciseId', p_exercise_id,
    'isCorrect', v_is_correct,
    'timestamp', (extract(epoch from clock_timestamp()) * 1000)::bigint
  );

  insert into public.user_progress as current_progress (user_id, lesson_id, score, attempts)
  values (auth.uid(), p_lesson_id, case when v_is_correct then 1 else 0 end, 1)
  on conflict (user_id, lesson_id) do update
  set score = current_progress.score + case when v_is_correct then 1 else 0 end,
      attempts = current_progress.attempts + 1;

  return jsonb_build_object(
    'is_correct', v_is_correct,
    'correct_answer', v_correct_answer,
    'correct_message', coalesce(v_correct_message, ''),
    'wrong_explanation', coalesce(nullif(v_wrong_explanation, ''), v_explanation, ''),
    'explanation', coalesce(nullif(v_wrong_explanation, ''), v_explanation, ''),
    'xp', v_xp,
    'hearts', v_hearts,
    'attempt', v_attempt
  );
end;
$$;

create or replace function public.studingo_complete_lesson(p_lesson_id text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_limit integer;
  v_done integer;
  v_last_active date;
  v_completed boolean;
  v_xp integer;
  v_diamonds integer;
  v_streak integer;
  v_daily_done integer;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select daily_challenge_limit into v_limit
  from public.app_settings
  where id = 'global';
  v_limit := coalesce(v_limit, 5);

  select daily_challenges_done, last_active_date
  into v_done, v_last_active
  from public.profiles
  where id = auth.uid()
  for update;
  if not found then
    raise exception 'Profile not found';
  end if;
  if v_last_active = current_date and v_done >= v_limit then
    raise exception 'Daily challenge limit reached';
  end if;

  if not exists (
    select 1
    from public.lessons l
    join public.units u on u.id = l.unit_id
    join public.subjects s on s.id = u.subject_id
    where l.id = p_lesson_id
      and ((l.status = 'published' and u.status = 'published' and s.status = 'published') or public.is_admin())
  ) then
    raise exception 'Lesson not found';
  end if;

  select completed into v_completed
  from public.user_progress
  where user_id = auth.uid() and lesson_id = p_lesson_id;

  if not coalesce(v_completed, false) then
    insert into public.user_progress as current_progress (user_id, lesson_id, completed, completed_at)
    values (auth.uid(), p_lesson_id, true, now())
    on conflict (user_id, lesson_id) do update
    set completed = true, completed_at = coalesce(current_progress.completed_at, now());

    update public.profiles
    set xp = xp + 20, diamonds = diamonds + 10
    where id = auth.uid();
  end if;

  update public.profiles
  set streak = case when last_active_date < current_date then streak + 1 else streak end,
      daily_challenges_done = case
        when last_active_date = current_date then daily_challenges_done + 1
        else 1
      end,
      last_active_date = current_date
  where id = auth.uid()
  returning xp, diamonds, streak, daily_challenges_done
  into v_xp, v_diamonds, v_streak, v_daily_done;

  return jsonb_build_object(
    'completed', true,
    'xp', v_xp,
    'diamonds', v_diamonds,
    'streak', v_streak,
    'daily_challenges_done', v_daily_done,
    'last_active_date', current_date
  );
end;
$$;

create or replace function public.studingo_buy_heart()
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_hearts integer;
  v_diamonds integer;
  v_max_hearts integer;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select hearts, diamonds, max_hearts into v_hearts, v_diamonds, v_max_hearts
  from public.profiles
  where id = auth.uid()
  for update;
  if not found then
    raise exception 'Profile not found';
  end if;
  if v_hearts >= v_max_hearts then
    raise exception 'Hearts are already full';
  end if;
  if v_diamonds < 20 then
    raise exception 'Not enough diamonds';
  end if;

  update public.profiles
  set diamonds = diamonds - 20,
      hearts = least(max_hearts, hearts + 1)
  where id = auth.uid()
  returning hearts, diamonds into v_hearts, v_diamonds;

  return jsonb_build_object('hearts', v_hearts, 'diamonds', v_diamonds);
end;
$$;

create or replace function public.studingo_admin_exercises()
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required';
  end if;
  return coalesce(
    (select jsonb_agg(to_jsonb(e) order by e.lesson_id, e.sort_order) from public.exercises e),
    '[]'::jsonb
  );
end;
$$;

revoke all on function public.handle_auth_user_profile() from public, anon, authenticated;
revoke all on function public.set_updated_at() from public, anon, authenticated;
revoke all on function public.is_admin() from public, anon;
revoke all on function public.studingo_check_answer(text, text, text) from public, anon;
revoke all on function public.studingo_update_profile_name(text) from public, anon;
revoke all on function public.studingo_complete_lesson(text) from public, anon;
revoke all on function public.studingo_admin_exercises() from public, anon;
revoke all on function public.studingo_buy_heart() from public, anon;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.studingo_check_answer(text, text, text) to authenticated;
grant execute on function public.studingo_update_profile_name(text) to authenticated;
grant execute on function public.studingo_complete_lesson(text) to authenticated;
grant execute on function public.studingo_admin_exercises() to authenticated;
grant execute on function public.studingo_buy_heart() to authenticated;

alter table public.profiles enable row level security;
alter table public.subjects enable row level security;
alter table public.units enable row level security;
alter table public.lessons enable row level security;
alter table public.exercises enable row level security;
alter table public.user_progress enable row level security;
alter table public.popups enable row level security;
alter table public.popup_reads enable row level security;
alter table public.app_settings enable row level security;

drop policy if exists "Profiles readable by authenticated" on public.profiles;
drop policy if exists "Users read own profile" on public.profiles;
drop policy if exists "Users update own profile" on public.profiles;
drop policy if exists "Admins update profiles" on public.profiles;
create policy "Users read own profile" on public.profiles
  for select to authenticated using (auth.uid() = id or public.is_admin());
create policy "Users update own profile" on public.profiles
  for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);
create policy "Admins update profiles" on public.profiles
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- Column grants prevent clients from changing role, XP, hearts, or admin-managed counters.
revoke update on public.profiles from anon, authenticated;
grant update (daily_goal_minutes, selected_subject_ids, avatar) on public.profiles to authenticated;

drop policy if exists "Published subjects readable" on public.subjects;
drop policy if exists "Admins manage subjects" on public.subjects;
create policy "Published subjects readable" on public.subjects
  for select to authenticated using (status = 'published' or public.is_admin());
create policy "Admins manage subjects" on public.subjects
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Published units readable" on public.units;
drop policy if exists "Admins manage units" on public.units;
create policy "Published units readable" on public.units
  for select to authenticated using (status = 'published' or public.is_admin());
create policy "Admins manage units" on public.units
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Published lessons readable" on public.lessons;
drop policy if exists "Admins manage lessons" on public.lessons;
create policy "Published lessons readable" on public.lessons
  for select to authenticated using (status = 'published' or public.is_admin());
create policy "Admins manage lessons" on public.lessons
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Exercises readable" on public.exercises;
drop policy if exists "Admins read exercises" on public.exercises;
drop policy if exists "Admins manage exercises" on public.exercises;
create policy "Admins read exercises" on public.exercises
  for select to authenticated using (public.is_admin());
create policy "Admins manage exercises" on public.exercises
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Users read own progress" on public.user_progress;
drop policy if exists "Users manage own progress" on public.user_progress;
drop policy if exists "Admins manage progress" on public.user_progress;
create policy "Users read own progress" on public.user_progress
  for select to authenticated using (auth.uid() = user_id or public.is_admin());
create policy "Admins manage progress" on public.user_progress
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Active popups readable" on public.popups;
drop policy if exists "Admins manage popups" on public.popups;
create policy "Active popups readable" on public.popups
  for select to authenticated using (is_active = true or public.is_admin());
create policy "Admins manage popups" on public.popups
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Users manage own popup reads" on public.popup_reads;
create policy "Users manage own popup reads" on public.popup_reads
  for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "Authenticated read settings" on public.app_settings;
drop policy if exists "Admins manage settings" on public.app_settings;
create policy "Authenticated read settings" on public.app_settings
  for select to authenticated using (true);
create policy "Admins manage settings" on public.app_settings
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

grant select on public.profiles, public.subjects, public.units, public.lessons,
  public.exercises, public.user_progress, public.popups, public.popup_reads, public.app_settings,
  public.leaderboard_profiles, public.exercise_questions
to authenticated;
grant insert, update, delete on public.subjects, public.units, public.lessons,
  public.exercises, public.popups, public.app_settings to authenticated;
grant insert, delete on public.popup_reads to authenticated;

insert into public.subjects (id, title, description, status, sort_order)
values ('subj-prog', 'أساسيات البرمجة', 'المتغيرات، الشروط، الحلقات، والدوال خطوة بخطوة', 'published', 1)
on conflict (id) do nothing;

insert into public.units (id, subject_id, title, subtitle, status, sort_order)
values ('unit-1', 'subj-prog', 'الوحدة ١: مدخل إلى البرمجة', 'المتغيرات، الطباعة، وأنواع البيانات', 'published', 1)
on conflict (id) do nothing;

insert into public.lessons (id, unit_id, title, status, sort_order)
values
  ('lesson-1', 'unit-1', 'المتغيرات والطباعة', 'published', 1),
  ('lesson-2', 'unit-1', 'الشروط والحلقات', 'published', 2)
on conflict (id) do nothing;

insert into public.exercises (id, lesson_id, type, prompt, code_lang, code_snippet, choices, correct_answer, explanation, sort_order)
values
  ('ex-1', 'lesson-1', 'mcq', 'ما الكلمة المفتاحية لتعريف متغير ثابت في JavaScript؟', 'javascript', 'const pi = 3.14;', '["let","const","var","static"]'::jsonb, 'const', 'تُستخدم const لتعريف متغير لا تتغير قيمته.', 1),
  ('ex-2', 'lesson-1', 'true_false', 'الدالة console.log() تُستخدم لطباعة المخرجات في الطرفية.', 'none', '', '["صح","خطأ"]'::jsonb, 'صح', 'نعم، console.log() تطبع القيم في وحدة التحكم.', 2),
  ('ex-3', 'lesson-2', 'mcq', 'أي جملة تُستخدم لاتخاذ قرار شرطي في البرمجة؟', 'none', '', '["for","if","while","return"]'::jsonb, 'if', 'جملة if تتحقق من شرط وتنفذ الكود إذا كان صحيحًا.', 1)
on conflict (id) do nothing;
