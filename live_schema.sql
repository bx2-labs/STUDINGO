


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE EXTENSION IF NOT EXISTS "pg_stat_statements" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "pgcrypto" WITH SCHEMA "extensions";






CREATE EXTENSION IF NOT EXISTS "supabase_vault" WITH SCHEMA "vault";






CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA "extensions";






CREATE OR REPLACE FUNCTION "public"."handle_auth_user_profile"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'public', 'auth', 'pg_temp'
    AS $_$
declare
  v_email text;
  is_verified_admin boolean := false;
  v_constraint_name text;
begin
  if to_regclass('public.profiles') is null
     or (
       select count(*)
       from information_schema.columns
       where table_schema = 'public'
         and table_name = 'profiles'
         and column_name in ('id', 'name', 'email', 'role', 'provider')
     ) <> 5 then
    raise warning
      'No profile created for auth user %: public.profiles or a required profile column is missing',
      new.id;
    return new;
  end if;

  v_email := lower(btrim(coalesce(new.email, '')));

  -- profiles.email is NOT NULL; do not manufacture a fake email for phone-only
  -- or otherwise email-less auth users.
  if v_email = '' then
    raise warning 'No profile created for auth user %: auth.users.email is empty', new.id;
    return new;
  end if;

  if new.email_confirmed_at is not null then
    -- The super-admin allowlist is optional across installations.
    if to_regclass('public.admin_emails') is not null
       and exists (
         select 1
         from information_schema.columns
         where table_schema = 'public'
           and table_name = 'admin_emails'
           and column_name = 'email'
       ) then
      execute
        'select exists (select 1 from public.admin_emails where email = $1)'
        into is_verified_admin
        using v_email;
    end if;

    if not is_verified_admin
       and to_regclass('public.admin_access_super_admin_emails') is not null
       and exists (
         select 1
         from information_schema.columns
         where table_schema = 'public'
           and table_name = 'admin_access_super_admin_emails'
           and column_name in ('email', 'is_active')
         group by table_name
         having count(*) = 2
       ) then
      execute
        'select exists (
           select 1
           from public.admin_access_super_admin_emails
           where email = $1 and is_active
         )'
        into is_verified_admin
        using v_email;
    end if;
  end if;

  -- Do not attempt a new insert if this installation has additional mandatory
  -- profile columns without defaults; the trigger cannot infer their values.
  if not exists (
       select 1 from public.profiles where id = new.id
     )
     and exists (
       select 1
       from pg_attribute a
       join pg_class c on c.oid = a.attrelid
       join pg_namespace n on n.oid = c.relnamespace
       left join pg_attrdef d
         on d.adrelid = a.attrelid and d.adnum = a.attnum
       where n.nspname = 'public'
         and c.relname = 'profiles'
         and a.attnum > 0
         and not a.attisdropped
         and a.attnotnull
         and a.attname not in ('id', 'name', 'email', 'role', 'provider')
         and a.attgenerated = ''
         and a.attidentity = ''
         and d.adbin is null
     ) then
    raise warning
      'No profile created for auth user %: public.profiles has an extra NOT NULL column without a default',
      new.id;
    return new;
  end if;

  begin
    insert into public.profiles (id, name, email, role, provider)
    values (
      new.id,
      coalesce(
        nullif(btrim(new.raw_user_meta_data->>'full_name'), ''),
        split_part(v_email, '@', 1)
      ),
      v_email,
      case when is_verified_admin then 'admin' else 'student' end,
      coalesce(
        nullif(new.raw_app_meta_data->>'provider', ''),
        'email'
      )
    )
    on conflict (id) do update
    set email = excluded.email,
        role = case
          when is_verified_admin then 'admin'
          else public.profiles.role
        end;
  exception
    when unique_violation then
      get stacked diagnostics v_constraint_name = constraint_name;

      -- A different auth user already owns this unique profile email. Never
      -- reassign that profile's id; allow auth.users to save and log the issue.
      if v_constraint_name = 'profiles_email_key' then
        raise warning
          'Profile not created/updated for auth user %: email % is already used by another profile',
          new.id, v_email;
        return new;
      end if;

      raise;
  end;

  return new;
end;
$_$;


ALTER FUNCTION "public"."handle_auth_user_profile"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_admin"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
    AS $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;


ALTER FUNCTION "public"."is_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."is_super_admin"() RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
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


ALTER FUNCTION "public"."is_super_admin"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_updated_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO 'public', 'pg_temp'
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;


ALTER FUNCTION "public"."set_updated_at"() OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."exercises" (
    "id" "text" NOT NULL,
    "lesson_id" "text" NOT NULL,
    "type" "text" NOT NULL,
    "prompt" "text" NOT NULL,
    "code_lang" "text" DEFAULT 'none'::"text" NOT NULL,
    "code_snippet" "text" DEFAULT ''::"text" NOT NULL,
    "choices" "jsonb" DEFAULT '[]'::"jsonb" NOT NULL,
    "correct_answer" "text" NOT NULL,
    "explanation" "text" DEFAULT ''::"text" NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "correct_message" "text" DEFAULT ''::"text" NOT NULL,
    "wrong_explanation" "text" DEFAULT ''::"text" NOT NULL,
    "correct_answers" "jsonb" DEFAULT '[]'::"jsonb" NOT NULL,
    "approval_status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "submitted_by" "uuid",
    CONSTRAINT "exercises_approval_status_check" CHECK (("approval_status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"]))),
    CONSTRAINT "exercises_type_check" CHECK (("type" = ANY (ARRAY['mcq'::"text", 'true_false'::"text", 'order'::"text", 'match'::"text", 'text'::"text"])))
);


ALTER TABLE "public"."exercises" OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_admin_exercises"() RETURNS SETOF "public"."exercises"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'public', 'pg_temp'
    AS $$
begin
  if auth.uid() is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and p.role = 'admin'
  ) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  return query
    select *
    from public.exercises
    order by sort_order asc nulls last, id asc;
end;
$$;


ALTER FUNCTION "public"."studingo_admin_exercises"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_buy_heart"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."studingo_buy_heart"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_check_answer"("p_lesson_id" "text", "p_exercise_id" "text", "p_answer" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
    AS $_$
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
$_$;


ALTER FUNCTION "public"."studingo_check_answer"("p_lesson_id" "text", "p_exercise_id" "text", "p_answer" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_complete_lesson"("p_lesson_id" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."studingo_complete_lesson"("p_lesson_id" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_enforce_approval_on_write"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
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


ALTER FUNCTION "public"."studingo_enforce_approval_on_write"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_list_regular_admins"() RETURNS TABLE("user_id" "uuid", "name" "text", "email" "text", "can_create" boolean, "can_edit" boolean, "can_delete" boolean, "granular_permissions" "jsonb")
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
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


ALTER FUNCTION "public"."studingo_list_regular_admins"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_normalize_answer"("p_answer" "text", "p_code_like" boolean) RETURNS "text"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO 'pg_catalog'
    AS $_$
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
$_$;


ALTER FUNCTION "public"."studingo_normalize_answer"("p_answer" "text", "p_code_like" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_sync_daily_state"() RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."studingo_sync_daily_state"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."studingo_update_profile_name"("p_name" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public', 'auth', 'pg_temp'
    AS $$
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


ALTER FUNCTION "public"."studingo_update_profile_name"("p_name" "text") OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."admin_access_super_admin_emails" (
    "email" "text" NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "admin_access_super_admin_emails_check" CHECK ((("email" = "lower"("btrim"("email"))) AND ("email" <> ''::"text")))
);


ALTER TABLE "public"."admin_access_super_admin_emails" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."admin_emails" (
    "email" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "admin_emails_email_check" CHECK ((("email" = "lower"("btrim"("email"))) AND ("email" <> ''::"text")))
);


ALTER TABLE "public"."admin_emails" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."admin_roles" (
    "user_id" "uuid" NOT NULL,
    "is_super_admin" boolean DEFAULT false NOT NULL,
    "can_create" boolean DEFAULT true NOT NULL,
    "can_edit" boolean DEFAULT true NOT NULL,
    "can_delete" boolean DEFAULT false NOT NULL,
    "allowed_year_ids" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "allowed_subject_ids" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "allowed_unit_ids" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "allowed_lesson_ids" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "granular_permissions" "jsonb" DEFAULT '{"units": {"edit": true, "create": true, "delete": false, "publish": false, "reorder": false}, "years": {"edit": false, "create": false, "delete": false, "publish": false, "reorder": false}, "lessons": {"edit": true, "create": true, "delete": false, "publish": false, "reorder": false}, "subjects": {"edit": true, "create": true, "delete": false, "publish": false, "reorder": false}, "exercises": {"edit": true, "create": true, "delete": false, "publish": false, "reorder": false}}'::"jsonb" NOT NULL
);


ALTER TABLE "public"."admin_roles" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."app_settings" (
    "id" "text" NOT NULL,
    "daily_challenge_limit" integer DEFAULT 5 NOT NULL,
    CONSTRAINT "app_settings_daily_challenge_limit_check" CHECK ((("daily_challenge_limit" >= 1) AND ("daily_challenge_limit" <= 50))),
    CONSTRAINT "app_settings_id_check" CHECK (("id" = 'global'::"text"))
);


ALTER TABLE "public"."app_settings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."education_years" (
    "id" "text" NOT NULL,
    "title" "text" NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "approval_status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "submitted_by" "uuid",
    CONSTRAINT "education_years_approval_status_check" CHECK (("approval_status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."education_years" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."lessons" (
    "id" "text" NOT NULL,
    "unit_id" "text" NOT NULL,
    "title" "text" NOT NULL,
    "status" "text" DEFAULT 'draft'::"text" NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "reward_diamonds" integer DEFAULT 10 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "approval_status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "submitted_by" "uuid",
    CONSTRAINT "lessons_approval_status_check" CHECK (("approval_status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"]))),
    CONSTRAINT "lessons_status_check" CHECK (("status" = ANY (ARRAY['draft'::"text", 'published'::"text"])))
);


ALTER TABLE "public"."lessons" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."subjects" (
    "id" "text" NOT NULL,
    "title" "text" NOT NULL,
    "description" "text" DEFAULT ''::"text" NOT NULL,
    "status" "text" DEFAULT 'draft'::"text" NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "approval_status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "submitted_by" "uuid",
    CONSTRAINT "subjects_approval_status_check" CHECK (("approval_status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"]))),
    CONSTRAINT "subjects_status_check" CHECK (("status" = ANY (ARRAY['draft'::"text", 'published'::"text"])))
);


ALTER TABLE "public"."subjects" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."units" (
    "id" "text" NOT NULL,
    "subject_id" "text" NOT NULL,
    "title" "text" NOT NULL,
    "subtitle" "text" DEFAULT ''::"text" NOT NULL,
    "status" "text" DEFAULT 'draft'::"text" NOT NULL,
    "sort_order" integer DEFAULT 0 NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "approval_status" "text" DEFAULT 'approved'::"text" NOT NULL,
    "submitted_by" "uuid",
    CONSTRAINT "units_approval_status_check" CHECK (("approval_status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"]))),
    CONSTRAINT "units_status_check" CHECK (("status" = ANY (ARRAY['draft'::"text", 'published'::"text"])))
);


ALTER TABLE "public"."units" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."exercise_questions" AS
 SELECT "e"."id",
    "e"."lesson_id",
    "e"."type",
    "e"."prompt",
    "e"."code_lang",
    "e"."code_snippet",
    "e"."choices",
    "e"."explanation",
    "e"."sort_order",
    "e"."correct_message",
    "e"."wrong_explanation"
   FROM ((("public"."exercises" "e"
     JOIN "public"."lessons" "l" ON (("l"."id" = "e"."lesson_id")))
     JOIN "public"."units" "u" ON (("u"."id" = "l"."unit_id")))
     JOIN "public"."subjects" "s" ON (("s"."id" = "u"."subject_id")))
  WHERE ((("l"."status" = 'published'::"text") AND ("u"."status" = 'published'::"text") AND ("s"."status" = 'published'::"text")) OR "public"."is_admin"());


ALTER VIEW "public"."exercise_questions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."profiles" (
    "id" "uuid" NOT NULL,
    "name" "text" DEFAULT 'طالب جديد'::"text" NOT NULL,
    "email" "text" NOT NULL,
    "role" "text" DEFAULT 'student'::"text" NOT NULL,
    "provider" "text" DEFAULT 'email'::"text" NOT NULL,
    "daily_goal_minutes" integer DEFAULT 10 NOT NULL,
    "selected_subject_ids" "text"[] DEFAULT '{}'::"text"[] NOT NULL,
    "streak" integer DEFAULT 1 NOT NULL,
    "xp" integer DEFAULT 0 NOT NULL,
    "diamonds" integer DEFAULT 50 NOT NULL,
    "hearts" integer DEFAULT 5 NOT NULL,
    "max_hearts" integer DEFAULT 5 NOT NULL,
    "daily_challenges_done" integer DEFAULT 0 NOT NULL,
    "last_active_date" "date" DEFAULT CURRENT_DATE NOT NULL,
    "avatar" "text",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "name_changed_at" timestamp with time zone,
    "selected_education_year_id" "text",
    CONSTRAINT "profiles_daily_challenges_done_check" CHECK (("daily_challenges_done" >= 0)),
    CONSTRAINT "profiles_daily_goal_minutes_check" CHECK (("daily_goal_minutes" = ANY (ARRAY[5, 10, 15, 20]))),
    CONSTRAINT "profiles_diamonds_check" CHECK (("diamonds" >= 0)),
    CONSTRAINT "profiles_hearts_check" CHECK (("hearts" >= 0)),
    CONSTRAINT "profiles_max_hearts_check" CHECK (("max_hearts" > 0)),
    CONSTRAINT "profiles_role_check" CHECK (("role" = ANY (ARRAY['student'::"text", 'admin'::"text"]))),
    CONSTRAINT "profiles_streak_check" CHECK (("streak" >= 0)),
    CONSTRAINT "profiles_xp_check" CHECK (("xp" >= 0))
);


ALTER TABLE "public"."profiles" OWNER TO "postgres";


CREATE OR REPLACE VIEW "public"."leaderboard_profiles" AS
 SELECT "id",
    "name",
    "selected_subject_ids",
    "streak",
    "xp",
    "avatar"
   FROM "public"."profiles";


ALTER VIEW "public"."leaderboard_profiles" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."popup_reads" (
    "user_id" "uuid" NOT NULL,
    "popup_id" "text" NOT NULL,
    "read_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."popup_reads" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."popups" (
    "id" "text" NOT NULL,
    "title" "text" NOT NULL,
    "body" "text" NOT NULL,
    "is_active" boolean DEFAULT true NOT NULL,
    "created_by" "uuid",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."popups" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."subject_year_links" (
    "subject_id" "text" NOT NULL,
    "year_id" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."subject_year_links" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."user_progress" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "lesson_id" "text" NOT NULL,
    "completed" boolean DEFAULT false NOT NULL,
    "score" integer DEFAULT 0 NOT NULL,
    "attempts" integer DEFAULT 0 NOT NULL,
    "completed_at" timestamp with time zone
);


ALTER TABLE "public"."user_progress" OWNER TO "postgres";


ALTER TABLE ONLY "public"."admin_access_super_admin_emails"
    ADD CONSTRAINT "admin_access_super_admin_emails_pkey" PRIMARY KEY ("email");



ALTER TABLE ONLY "public"."admin_emails"
    ADD CONSTRAINT "admin_emails_pkey" PRIMARY KEY ("email");



ALTER TABLE ONLY "public"."admin_roles"
    ADD CONSTRAINT "admin_roles_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."app_settings"
    ADD CONSTRAINT "app_settings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."education_years"
    ADD CONSTRAINT "education_years_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."exercises"
    ADD CONSTRAINT "exercises_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."lessons"
    ADD CONSTRAINT "lessons_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."popup_reads"
    ADD CONSTRAINT "popup_reads_pkey" PRIMARY KEY ("user_id", "popup_id");



ALTER TABLE ONLY "public"."popups"
    ADD CONSTRAINT "popups_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_email_key" UNIQUE ("email");



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."subject_year_links"
    ADD CONSTRAINT "subject_year_links_pkey" PRIMARY KEY ("subject_id", "year_id");



ALTER TABLE ONLY "public"."subjects"
    ADD CONSTRAINT "subjects_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."units"
    ADD CONSTRAINT "units_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."user_progress"
    ADD CONSTRAINT "user_progress_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."user_progress"
    ADD CONSTRAINT "user_progress_user_id_lesson_id_key" UNIQUE ("user_id", "lesson_id");



CREATE UNIQUE INDEX "education_years_title_unique" ON "public"."education_years" USING "btree" ("lower"("btrim"("title")));



CREATE INDEX "idx_exercises_lesson" ON "public"."exercises" USING "btree" ("lesson_id");



CREATE INDEX "idx_lessons_unit" ON "public"."lessons" USING "btree" ("unit_id");



CREATE INDEX "idx_profiles_selected_education_year" ON "public"."profiles" USING "btree" ("selected_education_year_id");



CREATE INDEX "idx_profiles_xp" ON "public"."profiles" USING "btree" ("xp" DESC);



CREATE INDEX "idx_progress_user" ON "public"."user_progress" USING "btree" ("user_id");



CREATE INDEX "idx_subject_year_links_year" ON "public"."subject_year_links" USING "btree" ("year_id");



CREATE INDEX "idx_units_subject" ON "public"."units" USING "btree" ("subject_id");



CREATE OR REPLACE TRIGGER "trg_admin_roles_updated_at" BEFORE UPDATE ON "public"."admin_roles" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



CREATE OR REPLACE TRIGGER "trg_enforce_approval_education_years" BEFORE INSERT OR UPDATE ON "public"."education_years" FOR EACH ROW EXECUTE FUNCTION "public"."studingo_enforce_approval_on_write"();



CREATE OR REPLACE TRIGGER "trg_enforce_approval_exercises" BEFORE INSERT OR UPDATE ON "public"."exercises" FOR EACH ROW EXECUTE FUNCTION "public"."studingo_enforce_approval_on_write"();



CREATE OR REPLACE TRIGGER "trg_enforce_approval_lessons" BEFORE INSERT OR UPDATE ON "public"."lessons" FOR EACH ROW EXECUTE FUNCTION "public"."studingo_enforce_approval_on_write"();



CREATE OR REPLACE TRIGGER "trg_enforce_approval_subjects" BEFORE INSERT OR UPDATE ON "public"."subjects" FOR EACH ROW EXECUTE FUNCTION "public"."studingo_enforce_approval_on_write"();



CREATE OR REPLACE TRIGGER "trg_enforce_approval_units" BEFORE INSERT OR UPDATE ON "public"."units" FOR EACH ROW EXECUTE FUNCTION "public"."studingo_enforce_approval_on_write"();



CREATE OR REPLACE TRIGGER "trg_profiles_updated_at" BEFORE UPDATE ON "public"."profiles" FOR EACH ROW EXECUTE FUNCTION "public"."set_updated_at"();



ALTER TABLE ONLY "public"."admin_roles"
    ADD CONSTRAINT "admin_roles_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."education_years"
    ADD CONSTRAINT "education_years_submitted_by_fkey" FOREIGN KEY ("submitted_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."exercises"
    ADD CONSTRAINT "exercises_lesson_id_fkey" FOREIGN KEY ("lesson_id") REFERENCES "public"."lessons"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."exercises"
    ADD CONSTRAINT "exercises_submitted_by_fkey" FOREIGN KEY ("submitted_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."lessons"
    ADD CONSTRAINT "lessons_submitted_by_fkey" FOREIGN KEY ("submitted_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."lessons"
    ADD CONSTRAINT "lessons_unit_id_fkey" FOREIGN KEY ("unit_id") REFERENCES "public"."units"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."popup_reads"
    ADD CONSTRAINT "popup_reads_popup_id_fkey" FOREIGN KEY ("popup_id") REFERENCES "public"."popups"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."popup_reads"
    ADD CONSTRAINT "popup_reads_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."popups"
    ADD CONSTRAINT "popups_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."profiles"
    ADD CONSTRAINT "profiles_selected_education_year_id_fkey" FOREIGN KEY ("selected_education_year_id") REFERENCES "public"."education_years"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."subject_year_links"
    ADD CONSTRAINT "subject_year_links_subject_id_fkey" FOREIGN KEY ("subject_id") REFERENCES "public"."subjects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."subject_year_links"
    ADD CONSTRAINT "subject_year_links_year_id_fkey" FOREIGN KEY ("year_id") REFERENCES "public"."education_years"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."subjects"
    ADD CONSTRAINT "subjects_submitted_by_fkey" FOREIGN KEY ("submitted_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."units"
    ADD CONSTRAINT "units_subject_id_fkey" FOREIGN KEY ("subject_id") REFERENCES "public"."subjects"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."units"
    ADD CONSTRAINT "units_submitted_by_fkey" FOREIGN KEY ("submitted_by") REFERENCES "public"."profiles"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."user_progress"
    ADD CONSTRAINT "user_progress_lesson_id_fkey" FOREIGN KEY ("lesson_id") REFERENCES "public"."lessons"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."user_progress"
    ADD CONSTRAINT "user_progress_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."profiles"("id") ON DELETE CASCADE;



CREATE POLICY "Active popups readable" ON "public"."popups" FOR SELECT TO "authenticated" USING ((("is_active" = true) OR "public"."is_admin"()));



CREATE POLICY "Admins manage education years" ON "public"."education_years" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins manage exercises" ON "public"."exercises" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins manage lessons" ON "public"."lessons" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins manage popups" ON "public"."popups" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins manage progress" ON "public"."user_progress" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins manage settings" ON "public"."app_settings" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins manage subject year links" ON "public"."subject_year_links" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins manage subjects" ON "public"."subjects" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins manage units" ON "public"."units" TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Admins read exercises" ON "public"."exercises" FOR SELECT TO "authenticated" USING ("public"."is_admin"());



CREATE POLICY "Admins read own role or super_admin reads non-super" ON "public"."admin_roles" FOR SELECT TO "authenticated" USING ((("auth"."uid"() = "user_id") OR ("public"."is_super_admin"() AND ("is_super_admin" = false))));



CREATE POLICY "Admins update profiles" ON "public"."profiles" FOR UPDATE TO "authenticated" USING ("public"."is_admin"()) WITH CHECK ("public"."is_admin"());



CREATE POLICY "Authenticated read settings" ON "public"."app_settings" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Education years readable" ON "public"."education_years" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Enforce scope on education_years delete" ON "public"."education_years" AS RESTRICTIVE FOR DELETE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_delete" AND ("education_years"."id" = ANY ("ar"."allowed_year_ids")))))));



CREATE POLICY "Enforce scope on education_years insert" ON "public"."education_years" AS RESTRICTIVE FOR INSERT TO "authenticated" WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_create"))))));



CREATE POLICY "Enforce scope on education_years update" ON "public"."education_years" AS RESTRICTIVE FOR UPDATE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND ("education_years"."id" = ANY ("ar"."allowed_year_ids"))))))) WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND ("education_years"."id" = ANY ("ar"."allowed_year_ids"))))))));



CREATE POLICY "Enforce scope on exercises delete" ON "public"."exercises" AS RESTRICTIVE FOR DELETE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_delete" AND ("exercises"."lesson_id" = ANY ("ar"."allowed_lesson_ids")))))));



CREATE POLICY "Enforce scope on exercises insert" ON "public"."exercises" AS RESTRICTIVE FOR INSERT TO "authenticated" WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_create"))))));



CREATE POLICY "Enforce scope on exercises update" ON "public"."exercises" AS RESTRICTIVE FOR UPDATE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND ("exercises"."lesson_id" = ANY ("ar"."allowed_lesson_ids"))))))) WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND ("exercises"."lesson_id" = ANY ("ar"."allowed_lesson_ids"))))))));



CREATE POLICY "Enforce scope on lessons delete" ON "public"."lessons" AS RESTRICTIVE FOR DELETE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_delete" AND (("lessons"."id" = ANY ("ar"."allowed_lesson_ids")) OR ("lessons"."unit_id" = ANY ("ar"."allowed_unit_ids"))))))));



CREATE POLICY "Enforce scope on lessons insert" ON "public"."lessons" AS RESTRICTIVE FOR INSERT TO "authenticated" WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_create"))))));



CREATE POLICY "Enforce scope on lessons update" ON "public"."lessons" AS RESTRICTIVE FOR UPDATE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND (("lessons"."id" = ANY ("ar"."allowed_lesson_ids")) OR ("lessons"."unit_id" = ANY ("ar"."allowed_unit_ids")))))))) WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND (("lessons"."id" = ANY ("ar"."allowed_lesson_ids")) OR ("lessons"."unit_id" = ANY ("ar"."allowed_unit_ids")))))))));



CREATE POLICY "Enforce scope on subjects delete" ON "public"."subjects" AS RESTRICTIVE FOR DELETE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_delete" AND ("subjects"."id" = ANY ("ar"."allowed_subject_ids")))))));



CREATE POLICY "Enforce scope on subjects insert" ON "public"."subjects" AS RESTRICTIVE FOR INSERT TO "authenticated" WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_create"))))));



CREATE POLICY "Enforce scope on subjects update" ON "public"."subjects" AS RESTRICTIVE FOR UPDATE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND ("subjects"."id" = ANY ("ar"."allowed_subject_ids"))))))) WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND ("subjects"."id" = ANY ("ar"."allowed_subject_ids"))))))));



CREATE POLICY "Enforce scope on units delete" ON "public"."units" AS RESTRICTIVE FOR DELETE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_delete" AND (("units"."id" = ANY ("ar"."allowed_unit_ids")) OR ("units"."subject_id" = ANY ("ar"."allowed_subject_ids"))))))));



CREATE POLICY "Enforce scope on units insert" ON "public"."units" AS RESTRICTIVE FOR INSERT TO "authenticated" WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_create"))))));



CREATE POLICY "Enforce scope on units update" ON "public"."units" AS RESTRICTIVE FOR UPDATE TO "authenticated" USING (("public"."is_super_admin"() OR (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND (("units"."id" = ANY ("ar"."allowed_unit_ids")) OR ("units"."subject_id" = ANY ("ar"."allowed_subject_ids")))))))) WITH CHECK (("public"."is_super_admin"() OR (("approval_status" = 'pending'::"text") AND (EXISTS ( SELECT 1
   FROM "public"."admin_roles" "ar"
  WHERE (("ar"."user_id" = "auth"."uid"()) AND "ar"."can_edit" AND (("units"."id" = ANY ("ar"."allowed_unit_ids")) OR ("units"."subject_id" = ANY ("ar"."allowed_subject_ids")))))))));



CREATE POLICY "Published lessons readable" ON "public"."lessons" FOR SELECT TO "authenticated" USING ((("status" = 'published'::"text") OR "public"."is_admin"()));



CREATE POLICY "Published subjects readable" ON "public"."subjects" FOR SELECT TO "authenticated" USING ((("status" = 'published'::"text") OR "public"."is_admin"()));



CREATE POLICY "Published units readable" ON "public"."units" FOR SELECT TO "authenticated" USING ((("status" = 'published'::"text") OR "public"."is_admin"()));



CREATE POLICY "Restrict pending education_years" ON "public"."education_years" AS RESTRICTIVE FOR SELECT TO "authenticated" USING ((("approval_status" = 'approved'::"text") OR "public"."is_super_admin"() OR ("public"."is_admin"() AND ("submitted_by" = "auth"."uid"()))));



CREATE POLICY "Restrict pending exercises" ON "public"."exercises" AS RESTRICTIVE FOR SELECT TO "authenticated" USING ((("approval_status" = 'approved'::"text") OR "public"."is_super_admin"() OR ("public"."is_admin"() AND ("submitted_by" = "auth"."uid"()))));



CREATE POLICY "Restrict pending lessons" ON "public"."lessons" AS RESTRICTIVE FOR SELECT TO "authenticated" USING ((("approval_status" = 'approved'::"text") OR "public"."is_super_admin"() OR ("public"."is_admin"() AND ("submitted_by" = "auth"."uid"()))));



CREATE POLICY "Restrict pending subjects" ON "public"."subjects" AS RESTRICTIVE FOR SELECT TO "authenticated" USING ((("approval_status" = 'approved'::"text") OR "public"."is_super_admin"() OR ("public"."is_admin"() AND ("submitted_by" = "auth"."uid"()))));



CREATE POLICY "Restrict pending units" ON "public"."units" AS RESTRICTIVE FOR SELECT TO "authenticated" USING ((("approval_status" = 'approved'::"text") OR "public"."is_super_admin"() OR ("public"."is_admin"() AND ("submitted_by" = "auth"."uid"()))));



CREATE POLICY "Subject year links readable" ON "public"."subject_year_links" FOR SELECT TO "authenticated" USING (true);



CREATE POLICY "Super_admin deletes non-super admin_roles" ON "public"."admin_roles" FOR DELETE TO "authenticated" USING (("public"."is_super_admin"() AND ("is_super_admin" = false)));



CREATE POLICY "Super_admin inserts non-super admin_roles" ON "public"."admin_roles" FOR INSERT TO "authenticated" WITH CHECK (("public"."is_super_admin"() AND ("is_super_admin" = false)));



CREATE POLICY "Super_admin updates non-super admin_roles" ON "public"."admin_roles" FOR UPDATE TO "authenticated" USING (("public"."is_super_admin"() AND ("is_super_admin" = false))) WITH CHECK (("public"."is_super_admin"() AND ("is_super_admin" = false)));



CREATE POLICY "Users manage own popup reads" ON "public"."popup_reads" TO "authenticated" USING (("auth"."uid"() = "user_id")) WITH CHECK (("auth"."uid"() = "user_id"));



CREATE POLICY "Users read own profile" ON "public"."profiles" FOR SELECT TO "authenticated" USING ((("auth"."uid"() = "id") OR "public"."is_admin"()));



CREATE POLICY "Users read own progress" ON "public"."user_progress" FOR SELECT TO "authenticated" USING ((("auth"."uid"() = "user_id") OR "public"."is_admin"()));



CREATE POLICY "Users update own profile" ON "public"."profiles" FOR UPDATE TO "authenticated" USING (("auth"."uid"() = "id")) WITH CHECK (("auth"."uid"() = "id"));



ALTER TABLE "public"."admin_access_super_admin_emails" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."admin_emails" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."admin_roles" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."app_settings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."education_years" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."exercises" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."lessons" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."popup_reads" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."popups" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."profiles" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."subject_year_links" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."subjects" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."units" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."user_progress" ENABLE ROW LEVEL SECURITY;




ALTER PUBLICATION "supabase_realtime" OWNER TO "postgres";


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";






















































































































































REVOKE ALL ON FUNCTION "public"."handle_auth_user_profile"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."handle_auth_user_profile"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."is_admin"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."is_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_admin"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."is_super_admin"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."is_super_admin"() TO "anon";
GRANT ALL ON FUNCTION "public"."is_super_admin"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."is_super_admin"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."set_updated_at"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_updated_at"() TO "service_role";



GRANT ALL ON TABLE "public"."exercises" TO "anon";
GRANT ALL ON TABLE "public"."exercises" TO "authenticated";
GRANT ALL ON TABLE "public"."exercises" TO "service_role";



REVOKE ALL ON FUNCTION "public"."studingo_admin_exercises"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."studingo_admin_exercises"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."studingo_admin_exercises"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."studingo_buy_heart"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."studingo_buy_heart"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."studingo_buy_heart"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."studingo_check_answer"("p_lesson_id" "text", "p_exercise_id" "text", "p_answer" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."studingo_check_answer"("p_lesson_id" "text", "p_exercise_id" "text", "p_answer" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."studingo_check_answer"("p_lesson_id" "text", "p_exercise_id" "text", "p_answer" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."studingo_complete_lesson"("p_lesson_id" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."studingo_complete_lesson"("p_lesson_id" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."studingo_complete_lesson"("p_lesson_id" "text") TO "service_role";



GRANT ALL ON FUNCTION "public"."studingo_enforce_approval_on_write"() TO "anon";
GRANT ALL ON FUNCTION "public"."studingo_enforce_approval_on_write"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."studingo_enforce_approval_on_write"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."studingo_list_regular_admins"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."studingo_list_regular_admins"() TO "anon";
GRANT ALL ON FUNCTION "public"."studingo_list_regular_admins"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."studingo_list_regular_admins"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."studingo_normalize_answer"("p_answer" "text", "p_code_like" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."studingo_normalize_answer"("p_answer" "text", "p_code_like" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."studingo_sync_daily_state"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."studingo_sync_daily_state"() TO "authenticated";
GRANT ALL ON FUNCTION "public"."studingo_sync_daily_state"() TO "service_role";



REVOKE ALL ON FUNCTION "public"."studingo_update_profile_name"("p_name" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."studingo_update_profile_name"("p_name" "text") TO "authenticated";
GRANT ALL ON FUNCTION "public"."studingo_update_profile_name"("p_name" "text") TO "service_role";


















GRANT ALL ON TABLE "public"."admin_access_super_admin_emails" TO "service_role";



GRANT ALL ON TABLE "public"."admin_emails" TO "service_role";



GRANT ALL ON TABLE "public"."admin_roles" TO "anon";
GRANT ALL ON TABLE "public"."admin_roles" TO "authenticated";
GRANT ALL ON TABLE "public"."admin_roles" TO "service_role";



GRANT ALL ON TABLE "public"."app_settings" TO "anon";
GRANT ALL ON TABLE "public"."app_settings" TO "authenticated";
GRANT ALL ON TABLE "public"."app_settings" TO "service_role";



GRANT ALL ON TABLE "public"."education_years" TO "anon";
GRANT ALL ON TABLE "public"."education_years" TO "authenticated";
GRANT ALL ON TABLE "public"."education_years" TO "service_role";



GRANT ALL ON TABLE "public"."lessons" TO "anon";
GRANT ALL ON TABLE "public"."lessons" TO "authenticated";
GRANT ALL ON TABLE "public"."lessons" TO "service_role";



GRANT ALL ON TABLE "public"."subjects" TO "anon";
GRANT ALL ON TABLE "public"."subjects" TO "authenticated";
GRANT ALL ON TABLE "public"."subjects" TO "service_role";



GRANT ALL ON TABLE "public"."units" TO "anon";
GRANT ALL ON TABLE "public"."units" TO "authenticated";
GRANT ALL ON TABLE "public"."units" TO "service_role";



GRANT ALL ON TABLE "public"."exercise_questions" TO "anon";
GRANT ALL ON TABLE "public"."exercise_questions" TO "authenticated";
GRANT ALL ON TABLE "public"."exercise_questions" TO "service_role";



GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."profiles" TO "anon";
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."profiles" TO "service_role";



GRANT UPDATE("daily_goal_minutes") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("selected_subject_ids") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("avatar") ON TABLE "public"."profiles" TO "authenticated";



GRANT UPDATE("selected_education_year_id") ON TABLE "public"."profiles" TO "authenticated";



GRANT ALL ON TABLE "public"."leaderboard_profiles" TO "anon";
GRANT ALL ON TABLE "public"."leaderboard_profiles" TO "authenticated";
GRANT ALL ON TABLE "public"."leaderboard_profiles" TO "service_role";



GRANT ALL ON TABLE "public"."popup_reads" TO "anon";
GRANT ALL ON TABLE "public"."popup_reads" TO "authenticated";
GRANT ALL ON TABLE "public"."popup_reads" TO "service_role";



GRANT ALL ON TABLE "public"."popups" TO "anon";
GRANT ALL ON TABLE "public"."popups" TO "authenticated";
GRANT ALL ON TABLE "public"."popups" TO "service_role";



GRANT ALL ON TABLE "public"."subject_year_links" TO "anon";
GRANT ALL ON TABLE "public"."subject_year_links" TO "authenticated";
GRANT ALL ON TABLE "public"."subject_year_links" TO "service_role";



GRANT ALL ON TABLE "public"."user_progress" TO "anon";
GRANT ALL ON TABLE "public"."user_progress" TO "authenticated";
GRANT ALL ON TABLE "public"."user_progress" TO "service_role";









ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "service_role";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "service_role";































