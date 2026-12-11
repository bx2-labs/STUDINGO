create table if not exists public.education_years (
  id text primary key,
  title text not null,
  sort_order integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.subject_year_links (
  subject_id text not null references public.subjects(id) on delete cascade,
  year_id text not null references public.education_years(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (subject_id, year_id)
);

create index if not exists idx_subject_year_links_year on public.subject_year_links(year_id);

insert into public.education_years (id, title, sort_order)
values ('year-1', 'السنة 1', 1)
on conflict (id) do nothing;

insert into public.subject_year_links (subject_id, year_id)
select subject.id, 'year-1'
from public.subjects as subject
where not exists (
  select 1
  from public.subject_year_links as link
  where link.subject_id = subject.id
)
on conflict (subject_id, year_id) do nothing;

alter table public.education_years enable row level security;
alter table public.subject_year_links enable row level security;

drop policy if exists "Education years readable" on public.education_years;
drop policy if exists "Admins manage education years" on public.education_years;
create policy "Education years readable" on public.education_years
  for select to authenticated using (true);
create policy "Admins manage education years" on public.education_years
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Subject year links readable" on public.subject_year_links;
drop policy if exists "Admins manage subject year links" on public.subject_year_links;
create policy "Subject year links readable" on public.subject_year_links
  for select to authenticated using (true);
create policy "Admins manage subject year links" on public.subject_year_links
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

grant select on public.education_years, public.subject_year_links to authenticated;
grant insert, update, delete on public.education_years, public.subject_year_links to authenticated;

create or replace function public.studingo_sync_daily_state()
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_streak integer;
  v_hearts integer;
  v_max_hearts integer;
  v_daily_done integer;
  v_last_active date;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  update public.profiles
  set streak = case
        when last_active_date = current_date then streak
        when last_active_date = current_date - 1 then streak + 1
        else 0
      end,
      hearts = case
        when last_active_date = current_date then hearts
        else max_hearts
      end,
      daily_challenges_done = case
        when last_active_date = current_date then daily_challenges_done
        else 0
      end,
      last_active_date = current_date
  where id = auth.uid()
  returning streak, hearts, max_hearts, daily_challenges_done, last_active_date
  into v_streak, v_hearts, v_max_hearts, v_daily_done, v_last_active;

  if not found then
    raise exception 'Profile not found';
  end if;

  return jsonb_build_object(
    'streak', v_streak,
    'hearts', v_hearts,
    'max_hearts', v_max_hearts,
    'daily_challenges_done', v_daily_done,
    'last_active_date', v_last_active
  );
end;
$$;

revoke all on function public.studingo_sync_daily_state() from public, anon;
grant execute on function public.studingo_sync_daily_state() to authenticated;

create or replace function public.studingo_normalize_answer(p_answer text, p_code_like boolean)
returns text
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  v_text text := normalize(coalesce(p_answer, ''), NFKC);
  v_result text := '';
  v_token text;
  v_char text;
  v_quote text;
  v_start integer;
  v_index integer := 1;
  v_length integer;
  v_two text;
  v_three text;
  v_four text;
begin
  if not coalesce(p_code_like, false) then
    v_text := regexp_replace(v_text, U&'[\0640\064B-\065F\0670\06D6-\06ED]', '', 'g');
    v_text := translate(v_text, 'أإآٱ', 'اااا');
    v_text := lower(regexp_replace(v_text, '[[:space:]]+', ' ', 'g'));
    v_text := regexp_replace(v_text, '[[:space:]]+\)', ')', 'g');
    v_text := regexp_replace(v_text, '[[:space:]]*([,.;:!?،؛؟])[[:space:]]*', '\1', 'g');
    return trim(v_text);
  end if;

  v_length := char_length(v_text);
  while v_index <= v_length loop
    v_char := substr(v_text, v_index, 1);
    if v_char ~ '[[:space:]]' then
      v_index := v_index + 1;
      continue;
    end if;

    v_start := v_index;
    if v_char = '"' or v_char = chr(39) or v_char = '`' then
      v_quote := v_char;
      v_index := v_index + 1;
      while v_index <= v_length loop
        v_char := substr(v_text, v_index, 1);
        if v_char = chr(92) then
          v_index := v_index + 2;
          continue;
        end if;
        v_index := v_index + 1;
        if v_char = v_quote then
          exit;
        end if;
      end loop;
    elsif v_char ~ '[A-Za-z_$]' then
      v_index := v_index + 1;
      while v_index <= v_length and substr(v_text, v_index, 1) ~ '[A-Za-z0-9_$]' loop
        v_index := v_index + 1;
      end loop;
    elsif v_char ~ '[0-9]' then
      v_index := v_index + 1;
      while v_index <= v_length and substr(v_text, v_index, 1) ~ '[0-9]' loop
        v_index := v_index + 1;
      end loop;
      if v_index < v_length
        and substr(v_text, v_index, 1) = '.'
        and substr(v_text, v_index + 1, 1) ~ '[0-9]' then
        v_index := v_index + 2;
        while v_index <= v_length and substr(v_text, v_index, 1) ~ '[0-9]' loop
          v_index := v_index + 1;
        end loop;
      end if;
    else
      v_four := substr(v_text, v_index, 4);
      v_three := substr(v_text, v_index, 3);
      v_two := substr(v_text, v_index, 2);
      if v_four = '>>>=' then
        v_index := v_index + 4;
      elsif v_three in ('===', '!==', '<<=', '>>=', '**=', '&&=', '||=', '??=') then
        v_index := v_index + 3;
      elsif v_two in ('=>', '==', '!=', '<=', '>=', '&&', '||', '++', '--', '+=', '-=', '*=', '/=', '%=', '**', '?.', '??', '::') then
        v_index := v_index + 2;
      else
        v_index := v_index + 1;
      end if;
    end if;

    v_token := substr(v_text, v_start, v_index - v_start);
    v_result := v_result || v_token || chr(31);
  end loop;

  return v_result;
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
  v_correct_answers jsonb;
  v_submitted_answer text;
  v_alternative_answer text;
  v_normalized_submitted text;
  v_normalized_correct text;
  v_choices jsonb;
  v_code_lang text;
  v_exercise_type text;
  v_code_detection text;
  v_code_like boolean;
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

  perform public.studingo_sync_daily_state();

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

  select e.correct_answer, e.correct_answers, e.choices, e.code_lang, e.type,
    e.correct_message, e.wrong_explanation, e.explanation
  into v_correct_answer, v_correct_answers, v_choices, v_code_lang, v_exercise_type,
    v_correct_message, v_wrong_explanation, v_explanation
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

  v_code_detection := concat_ws(' ', v_submitted_answer, v_correct_answer, coalesce(v_correct_answers, '[]'::jsonb)::text, coalesce(v_choices, '[]'::jsonb)::text);
  v_code_like := coalesce(v_code_lang, 'none') <> 'none'
    or (
      (v_code_detection ~ '[=<>]' or v_code_detection ~ '&&|\|\||\+\+|--')
      or (
        v_exercise_type = 'order'
        and (
          exists (
            select 1
            from jsonb_array_elements_text(coalesce(v_choices, '[]'::jsonb)) as token(value)
            where token.value in ('+', '-', '*', '/', '%', '&&', '||', '==', '===', '!=', '<=', '>=', '=', '<', '>')
          )
          or (
            v_code_detection ~* '(^|[^[:alnum:]_])(if|for|while|switch|function|return|const|let|var|def|class)([^[:alnum:]_]|$)'
            and v_code_detection ~ '[()]'
          )
        )
      )
    );

  v_normalized_submitted := public.studingo_normalize_answer(v_submitted_answer, v_code_like);
  v_normalized_correct := public.studingo_normalize_answer(v_correct_answer, v_code_like);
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
      v_normalized_correct := public.studingo_normalize_answer(v_alternative_answer, v_code_like);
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

  perform public.studingo_sync_daily_state();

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
  set daily_challenges_done = daily_challenges_done + 1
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

revoke all on function public.studingo_normalize_answer(text, boolean) from public, anon, authenticated;
revoke all on function public.studingo_check_answer(text, text, text) from public, anon;
revoke all on function public.studingo_complete_lesson(text) from public, anon;
grant execute on function public.studingo_check_answer(text, text, text) to authenticated;
grant execute on function public.studingo_complete_lesson(text) to authenticated;

notify pgrst, 'reload schema';
