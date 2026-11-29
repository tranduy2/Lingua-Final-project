-- Make lesson XP server-controlled and award it only once per user/lesson.
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS total_xp INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS current_streak INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS longest_streak INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_activity_date DATE,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

UPDATE public.profiles
SET total_xp = COALESCE(total_xp, 0),
    current_streak = COALESCE(current_streak, 0),
    longest_streak = COALESCE(longest_streak, 0)
WHERE total_xp IS NULL
   OR current_streak IS NULL
   OR longest_streak IS NULL;

CREATE TABLE IF NOT EXISTS public.user_lesson_xp_awards (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  lesson_id UUID NOT NULL REFERENCES public.lessons(id) ON DELETE CASCADE,
  xp_awarded INTEGER NOT NULL DEFAULT 0 CHECK (xp_awarded >= 0),
  awarded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, lesson_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_lesson_xp_awards
  ON public.user_lesson_xp_awards(user_id, lesson_id);

ALTER TABLE public.user_lesson_xp_awards ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view own XP awards" ON public.user_lesson_xp_awards;
CREATE POLICY "Users can view own XP awards"
ON public.user_lesson_xp_awards FOR SELECT TO authenticated
USING (auth.uid() = user_id);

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
  v_today DATE := CURRENT_DATE;
  v_last_activity DATE;
  v_current_streak INTEGER;
  v_longest_streak INTEGER;
  v_total_xp INTEGER;
  v_max_xp INTEGER;
  v_awarded_xp INTEGER;
  v_already_awarded BOOLEAN := FALSE;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF p_xp_amount IS NULL OR p_xp_amount < 0 THEN
    RAISE EXCEPTION 'Invalid XP amount';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.lessons WHERE id = p_lesson_id) THEN
    RAISE EXCEPTION 'Lesson not found';
  END IF;

  INSERT INTO public.profiles (id, total_xp, current_streak, longest_streak)
  VALUES (v_user_id, 0, 0, 0)
  ON CONFLICT (id) DO NOTHING;

  IF EXISTS (
    SELECT 1
    FROM public.user_lesson_xp_awards
    WHERE user_id = v_user_id AND lesson_id = p_lesson_id
  ) THEN
    v_already_awarded := TRUE;

    SELECT COALESCE(total_xp, 0), COALESCE(current_streak, 0)
    INTO v_total_xp, v_current_streak
    FROM public.profiles
    WHERE id = v_user_id;

    RETURN jsonb_build_object(
      'totalXp', v_total_xp,
      'currentStreak', v_current_streak,
      'xpEarned', 0,
      'alreadyAwarded', TRUE
    );
  END IF;

  SELECT COALESCE(COUNT(*), 0) * 10
  INTO v_max_xp
  FROM public.exercises
  WHERE lesson_id = p_lesson_id;

  v_awarded_xp := LEAST(GREATEST(p_xp_amount, 0), GREATEST(v_max_xp, 0));

  SELECT last_activity_date, COALESCE(current_streak, 0),
         COALESCE(longest_streak, 0), COALESCE(total_xp, 0)
  INTO v_last_activity, v_current_streak, v_longest_streak, v_total_xp
  FROM public.profiles
  WHERE id = v_user_id
  FOR UPDATE;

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
  v_total_xp := v_total_xp + v_awarded_xp;

  UPDATE public.profiles
  SET total_xp = v_total_xp,
      current_streak = v_current_streak,
      longest_streak = v_longest_streak,
      last_activity_date = v_today,
      updated_at = NOW()
  WHERE id = v_user_id;

  INSERT INTO public.user_lesson_xp_awards (
    user_id, lesson_id, xp_awarded, awarded_at
  )
  VALUES (v_user_id, p_lesson_id, v_awarded_xp, NOW());

  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'user_lesson_progress'
  ) THEN
    INSERT INTO public.user_lesson_progress (
      user_id, lesson_id, status, score, attempts, completed_at, last_attempt_at
    )
    VALUES (
      v_user_id, p_lesson_id, 'completed', v_awarded_xp, 1, NOW(), NOW()
    )
    ON CONFLICT (user_id, lesson_id)
    DO UPDATE SET
      status = 'completed',
      score = GREATEST(public.user_lesson_progress.score, EXCLUDED.score),
      attempts = public.user_lesson_progress.attempts + 1,
      completed_at = NOW(),
      last_attempt_at = NOW();
  END IF;

  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'user_daily_activity'
  ) THEN
    INSERT INTO public.user_daily_activity (
      user_id, activity_date, xp_earned, lessons_completed
    )
    VALUES (v_user_id, v_today, v_awarded_xp, 1)
    ON CONFLICT (user_id, activity_date)
    DO UPDATE SET
      xp_earned = public.user_daily_activity.xp_earned + EXCLUDED.xp_earned,
      lessons_completed = public.user_daily_activity.lessons_completed + 1;
  END IF;

  RETURN jsonb_build_object(
    'totalXp', v_total_xp,
    'currentStreak', v_current_streak,
    'xpEarned', v_awarded_xp,
    'alreadyAwarded', v_already_awarded
  );
END;
$$;

REVOKE ALL ON FUNCTION public.complete_lesson(UUID, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.complete_lesson(UUID, INTEGER) TO authenticated;
