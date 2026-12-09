-- Incremental Supabase update for existing Studingo installations.
-- Run this file in the Supabase SQL Editor; do not replace the full schema.

-- Quiz feedback fields: keep the names used by app.js and the exercises table.
alter table public.exercises
  add column if not exists correct_message text not null default '',
  add column if not exists wrong_explanation text not null default '';

-- Keep the old single explanation available as incorrect-answer guidance.
update public.exercises
set wrong_explanation = explanation
where wrong_explanation = '' and explanation <> '';

create or replace view public.exercise_questions as
select e.id, e.lesson_id, e.type, e.prompt, e.code_lang, e.code_snippet, e.choices, e.explanation, e.sort_order,
       e.correct_message, e.wrong_explanation
from public.exercises e
join public.lessons l on l.id = e.lesson_id
join public.units u on u.id = l.unit_id
join public.subjects s on s.id = u.subject_id
where l.status = 'published' and u.status = 'published' and s.status = 'published';
grant select on public.exercise_questions to authenticated;

-- Profile/admin updates from the previous incremental release.
alter table public.profiles
  add column if not exists name_changed_at timestamptz;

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

-- Promote verified allowlisted accounts without demoting existing administrators.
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

-- Keep the 30-day name limit enforced by Supabase, not just by the UI.
revoke update on public.profiles from public, anon, authenticated;
grant update (daily_goal_minutes, selected_subject_ids, avatar)
  on public.profiles to authenticated;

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

revoke all on function public.studingo_check_answer(text, text, text) from public, anon;
grant execute on function public.studingo_check_answer(text, text, text) to authenticated;

notify pgrst, 'reload schema';
