-- Recalculate historical answer flags from stored answers and canonical exercise answers.
UPDATE public.user_exercise_progress AS progress
SET is_correct = EXISTS (
  SELECT 1
  FROM public.exercises AS exercise
  CROSS JOIN LATERAL unnest(string_to_array(COALESCE(exercise.correct_answer, ''), '|')) AS answer(value)
  WHERE exercise.id = progress.exercise_id
    AND regexp_replace(lower(btrim(answer.value)), '[[:space:][:punct:]]+', ' ', 'g') =
        regexp_replace(lower(btrim(COALESCE(progress.user_answer, ''))), '[[:space:][:punct:]]+', ' ', 'g')
);

-- Do not allow direct writes of answer verdicts or XP-award records from clients.
DROP POLICY IF EXISTS "Users can manage own exercise progress" ON public.user_exercise_progress;
DROP POLICY IF EXISTS "Users can view own exercise progress" ON public.user_exercise_progress;
CREATE POLICY "Users can view own exercise progress"
ON public.user_exercise_progress FOR SELECT TO authenticated
USING (auth.uid() = user_id);
REVOKE INSERT, UPDATE, DELETE ON public.user_exercise_progress FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.user_exercise_progress TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.user_lesson_xp_awards FROM PUBLIC, anon, authenticated;

-- Replace the client-verdict RPC with one that derives correctness in Postgres.
REVOKE ALL ON FUNCTION public.record_exercise_answer(UUID, BOOLEAN, TEXT, INTEGER)
  FROM PUBLIC, anon, authenticated;
DROP FUNCTION IF EXISTS public.record_exercise_answer(UUID, BOOLEAN, TEXT, INTEGER);

CREATE FUNCTION public.record_exercise_answer(
  p_exercise_id UUID,
  p_user_answer TEXT DEFAULT NULL,
  p_time_spent_seconds INTEGER DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_correct_answer TEXT;
  v_is_correct BOOLEAN := FALSE;
  v_normalized_user_answer TEXT;
  v_attempts INTEGER;
  v_today DATE := CURRENT_DATE;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF p_user_answer IS NOT NULL AND length(p_user_answer) > 1000 THEN
    RAISE EXCEPTION 'Answer is too long';
  END IF;

  IF p_time_spent_seconds IS NOT NULL AND (p_time_spent_seconds < 0 OR p_time_spent_seconds > 3600) THEN
    RAISE EXCEPTION 'Invalid time spent';
  END IF;

  SELECT correct_answer
  INTO v_correct_answer
  FROM public.exercises
  WHERE id = p_exercise_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Exercise not found';
  END IF;

  v_normalized_user_answer := regexp_replace(
    lower(btrim(COALESCE(p_user_answer, ''))),
    '[[:space:][:punct:]]+',
    ' ',
    'g'
  );

  SELECT EXISTS (
    SELECT 1
    FROM unnest(string_to_array(COALESCE(v_correct_answer, ''), '|')) AS accepted(value)
    WHERE regexp_replace(lower(btrim(accepted.value)), '[[:space:][:punct:]]+', ' ', 'g') = v_normalized_user_answer
      AND v_normalized_user_answer <> ''
  ) INTO v_is_correct;

  INSERT INTO public.user_exercise_progress (
    user_id, exercise_id, is_correct, user_answer, attempts,
    time_spent_seconds, completed_at
  )
  VALUES (v_user_id, p_exercise_id, v_is_correct, p_user_answer, 1, p_time_spent_seconds, NOW())
  ON CONFLICT (user_id, exercise_id)
  DO UPDATE SET
    is_correct = EXCLUDED.is_correct,
    user_answer = EXCLUDED.user_answer,
    attempts = public.user_exercise_progress.attempts + 1,
    time_spent_seconds = COALESCE(EXCLUDED.time_spent_seconds, public.user_exercise_progress.time_spent_seconds),
    completed_at = NOW()
  RETURNING attempts INTO v_attempts;

  INSERT INTO public.user_daily_activity (user_id, activity_date, exercises_completed)
  VALUES (v_user_id, v_today, 1)
  ON CONFLICT (user_id, activity_date)
  DO UPDATE SET exercises_completed = public.user_daily_activity.exercises_completed + 1;

  RETURN jsonb_build_object('attempts', v_attempts, 'isCorrect', v_is_correct);
END;
$$;

REVOKE ALL ON FUNCTION public.record_exercise_answer(UUID, TEXT, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_exercise_answer(UUID, TEXT, INTEGER) TO authenticated;

-- Replace the XP-accepting signature. XP is derived only from persisted, verified answers.
REVOKE ALL ON FUNCTION public.complete_lesson(UUID, INTEGER) FROM PUBLIC, anon, authenticated;
DROP FUNCTION IF EXISTS public.complete_lesson(UUID, INTEGER);

CREATE FUNCTION public.complete_lesson(p_lesson_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_today DATE := CURRENT_DATE;
  v_last_activity DATE;
  v_current_streak INTEGER;
  v_longest_streak INTEGER;
  v_total_xp INTEGER;
  v_xp_earned INTEGER;
  v_awarded_xp INTEGER;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.lessons WHERE id = p_lesson_id) THEN
    RAISE EXCEPTION 'Lesson not found';
  END IF;

  INSERT INTO public.profiles (id, total_xp, current_streak, longest_streak)
  VALUES (v_user_id, 0, 0, 0)
  ON CONFLICT (id) DO NOTHING;

  SELECT last_activity_date, COALESCE(current_streak, 0),
         COALESCE(longest_streak, 0), COALESCE(total_xp, 0)
  INTO v_last_activity, v_current_streak, v_longest_streak, v_total_xp
  FROM public.profiles
  WHERE id = v_user_id
  FOR UPDATE;

  SELECT xp_awarded INTO v_awarded_xp
  FROM public.user_lesson_xp_awards
  WHERE user_id = v_user_id AND lesson_id = p_lesson_id;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'totalXp', v_total_xp,
      'currentStreak', v_current_streak,
      'xpEarned', 0,
      'alreadyAwarded', TRUE
    );
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.exercises AS exercise
    WHERE exercise.lesson_id = p_lesson_id
      AND NOT EXISTS (
        SELECT 1
        FROM public.user_exercise_progress AS progress
        WHERE progress.user_id = v_user_id
          AND progress.exercise_id = exercise.id
      )
  ) THEN
    RAISE EXCEPTION 'Lesson exercises are not all attempted';
  END IF;

  SELECT COUNT(*) FILTER (
    WHERE EXISTS (
      SELECT 1
      FROM unnest(string_to_array(COALESCE(exercise.correct_answer, ''), '|')) AS accepted(value)
      WHERE regexp_replace(lower(btrim(accepted.value)), '[[:space:][:punct:]]+', ' ', 'g') =
            regexp_replace(lower(btrim(COALESCE(progress.user_answer, ''))), '[[:space:][:punct:]]+', ' ', 'g')
        AND btrim(COALESCE(progress.user_answer, '')) <> ''
    )
  ) * 10
  INTO v_xp_earned
  FROM public.exercises AS exercise
  JOIN public.user_exercise_progress AS progress
    ON progress.exercise_id = exercise.id
   AND progress.user_id = v_user_id
  WHERE exercise.lesson_id = p_lesson_id;

  v_xp_earned := COALESCE(v_xp_earned, 0);

  IF v_last_activity IS NULL OR v_last_activity < v_today - 1 THEN
    v_current_streak := 1;
  ELSIF v_last_activity = v_today - 1 THEN
    v_current_streak := v_current_streak + 1;
  ELSIF v_last_activity = v_today THEN
    v_current_streak := GREATEST(v_current_streak, 1);
  ELSE
    v_current_streak := 1;
  END IF;

  v_longest_streak := GREATEST(v_longest_streak, v_current_streak);
  v_total_xp := v_total_xp + v_xp_earned;

  UPDATE public.profiles
  SET total_xp = v_total_xp,
      current_streak = v_current_streak,
      longest_streak = v_longest_streak,
      last_activity_date = v_today,
      updated_at = NOW()
  WHERE id = v_user_id;

  INSERT INTO public.user_lesson_xp_awards (user_id, lesson_id, xp_awarded, awarded_at)
  VALUES (v_user_id, p_lesson_id, v_xp_earned, NOW())
  ON CONFLICT (user_id, lesson_id) DO NOTHING;

  INSERT INTO public.user_lesson_progress (
    user_id, lesson_id, status, score, attempts, completed_at, last_attempt_at
  )
  VALUES (v_user_id, p_lesson_id, 'completed', v_xp_earned, 1, NOW(), NOW())
  ON CONFLICT (user_id, lesson_id)
  DO UPDATE SET
    status = 'completed',
    score = GREATEST(public.user_lesson_progress.score, EXCLUDED.score),
    attempts = public.user_lesson_progress.attempts + 1,
    completed_at = NOW(),
    last_attempt_at = NOW();

  INSERT INTO public.user_daily_activity (user_id, activity_date, xp_earned, lessons_completed)
  VALUES (v_user_id, v_today, v_xp_earned, 1)
  ON CONFLICT (user_id, activity_date)
  DO UPDATE SET
    xp_earned = public.user_daily_activity.xp_earned + EXCLUDED.xp_earned,
    lessons_completed = public.user_daily_activity.lessons_completed + 1;

  RETURN jsonb_build_object(
    'totalXp', v_total_xp,
    'currentStreak', v_current_streak,
    'xpEarned', v_xp_earned,
    'alreadyAwarded', FALSE
  );
END;
$$;

REVOKE ALL ON FUNCTION public.complete_lesson(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.complete_lesson(UUID) TO authenticated;
