-- Atomic lesson completion, XP update, streak update, and daily activity tracking
CREATE OR REPLACE FUNCTION public.complete_lesson(
  p_lesson_id UUID,
  p_xp_amount INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_last_activity DATE;
  v_today DATE := CURRENT_DATE;
  v_current_streak INTEGER;
  v_longest_streak INTEGER;
  v_total_xp INTEGER;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF p_xp_amount IS NULL OR p_xp_amount < 0 OR p_xp_amount > 10000 THEN
    RAISE EXCEPTION 'Invalid XP amount';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.lessons WHERE id = p_lesson_id) THEN
    RAISE EXCEPTION 'Lesson not found';
  END IF;

  -- Create the profile if the signup trigger or an older migration missed it.
  INSERT INTO public.profiles (id, total_xp, current_streak, longest_streak)
  VALUES (v_user_id, 0, 0, 0)
  ON CONFLICT (id) DO NOTHING;

  SELECT last_activity_date, current_streak, longest_streak, total_xp
  INTO v_last_activity, v_current_streak, v_longest_streak, v_total_xp
  FROM public.profiles
  WHERE id = v_user_id
  FOR UPDATE;

  IF v_last_activity IS NULL OR v_last_activity < v_today - 1 THEN
    v_current_streak := 1;
  ELSIF v_last_activity = v_today - 1 THEN
    v_current_streak := COALESCE(v_current_streak, 0) + 1;
  ELSIF v_last_activity = v_today THEN
    v_current_streak := GREATEST(COALESCE(v_current_streak, 0), 1);
  ELSE
    v_current_streak := 1;
  END IF;

  v_longest_streak := GREATEST(COALESCE(v_longest_streak, 0), v_current_streak);
  v_total_xp := COALESCE(v_total_xp, 0) + p_xp_amount;

  UPDATE public.profiles
  SET
    total_xp = v_total_xp,
    current_streak = v_current_streak,
    longest_streak = v_longest_streak,
    last_activity_date = v_today,
    updated_at = NOW()
  WHERE id = v_user_id;

  INSERT INTO public.user_lesson_progress (
    user_id, lesson_id, status, score, attempts, completed_at, last_attempt_at
  )
  VALUES (
    v_user_id, p_lesson_id, 'completed', p_xp_amount, 1, NOW(), NOW()
  )
  ON CONFLICT (user_id, lesson_id)
  DO UPDATE SET
    status = 'completed',
    score = GREATEST(public.user_lesson_progress.score, EXCLUDED.score),
    attempts = public.user_lesson_progress.attempts + 1,
    completed_at = NOW(),
    last_attempt_at = NOW();

  INSERT INTO public.user_daily_activity (
    user_id, activity_date, xp_earned, lessons_completed, exercises_completed
  )
  VALUES (v_user_id, v_today, p_xp_amount, 1, 0)
  ON CONFLICT (user_id, activity_date)
  DO UPDATE SET
    xp_earned = public.user_daily_activity.xp_earned + p_xp_amount,
    lessons_completed = public.user_daily_activity.lessons_completed + 1;

  RETURN jsonb_build_object(
    'totalXp', v_total_xp,
    'currentStreak', v_current_streak
  );
END;
$$;

REVOKE ALL ON FUNCTION public.complete_lesson(UUID, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.complete_lesson(UUID, INTEGER) TO authenticated;
