alter table public.exercises
  add column if not exists correct_answers jsonb;

update public.exercises
set correct_answers = '[]'::jsonb
where correct_answers is null;

alter table public.exercises
  alter column correct_answers set default '[]'::jsonb,
  alter column correct_answers set not null;

create or replace function public.studingo_check_answer(p_lesson_id text, p_exercise_id text, p_answer text)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_correct_answer text;
  v_correct_answers jsonb;
  v_submitted_answer text;
  v_alternative_answer text;
  v_normalized_submitted text;
  v_normalized_correct text;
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

  select e.correct_answer, e.correct_answers, e.choices, e.correct_message, e.wrong_explanation, e.explanation
  into v_correct_answer, v_correct_answers, v_choices, v_correct_message, v_wrong_explanation, v_explanation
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

  v_normalized_submitted := lower(regexp_replace(trim(v_submitted_answer), '[[:space:]]+\)', ')', 'g'));
  v_normalized_correct := lower(regexp_replace(trim(v_correct_answer), '[[:space:]]+\)', ')', 'g'));
  v_is_correct := v_normalized_submitted = v_normalized_correct;

  if not v_is_correct then
    for v_alternative_answer in
      select answer.value
      from jsonb_array_elements_text(coalesce(v_correct_answers, '[]'::jsonb)) as answer(value)
    loop
      v_choice_index := null;
      if btrim(v_alternative_answer) ~ '^[0-9]{1,6}$' then
        v_choice_index := btrim(v_alternative_answer)::integer;
      elsif btrim(v_alternative_answer) in ('أ', 'ب', 'ج', 'د') then
        v_choice_index := case btrim(v_alternative_answer)
          when 'أ' then 0
          when 'ب' then 1
          when 'ج' then 2
          when 'د' then 3
        end;
      end if;
      if v_choice_index between 0 and jsonb_array_length(coalesce(v_choices, '[]'::jsonb)) - 1 then
        v_alternative_answer := v_choices ->> v_choice_index;
      end if;
      v_normalized_correct := lower(regexp_replace(trim(v_alternative_answer), '[[:space:]]+\)', ')', 'g'));
      if v_normalized_submitted = v_normalized_correct then
        v_is_correct := true;
        exit;
      end if;
    end loop;
  end if;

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
