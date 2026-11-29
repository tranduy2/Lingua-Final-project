-- Sync the core learning tables to the actual application schema.
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS hearts INTEGER DEFAULT 5,
  ADD COLUMN IF NOT EXISTS role TEXT DEFAULT 'user',
  ADD COLUMN IF NOT EXISTS total_xp INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS current_streak INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS longest_streak INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_activity_date DATE,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

UPDATE public.profiles
SET hearts = GREATEST(0, LEAST(COALESCE(hearts, 5), 5)),
    role = COALESCE(role, 'user'),
    total_xp = COALESCE(total_xp, 0),
    current_streak = COALESCE(current_streak, 0),
    longest_streak = COALESCE(longest_streak, 0)
WHERE hearts IS NULL OR role IS NULL OR total_xp IS NULL
   OR current_streak IS NULL OR longest_streak IS NULL;

CREATE TABLE IF NOT EXISTS public.user_lesson_progress (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  lesson_id UUID NOT NULL REFERENCES public.lessons(id) ON DELETE CASCADE,
  status TEXT DEFAULT 'not_started' CHECK (status IN ('not_started', 'in_progress', 'completed')),
  score INTEGER DEFAULT 0,
  attempts INTEGER DEFAULT 0,
  completed_at TIMESTAMPTZ,
  last_attempt_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (user_id, lesson_id)
);

ALTER TABLE public.user_lesson_progress
  ADD COLUMN IF NOT EXISTS id UUID DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'not_started',
  ADD COLUMN IF NOT EXISTS score INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS attempts INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS last_attempt_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_lesson_progress
  ON public.user_lesson_progress(user_id, lesson_id);

CREATE TABLE IF NOT EXISTS public.user_exercise_progress (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  exercise_id UUID NOT NULL REFERENCES public.exercises(id) ON DELETE CASCADE,
  is_correct BOOLEAN,
  user_answer TEXT,
  attempts INTEGER DEFAULT 1,
  time_spent_seconds INTEGER,
  completed_at TIMESTAMPTZ DEFAULT NOW(),
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (user_id, exercise_id)
);

ALTER TABLE public.user_exercise_progress
  ADD COLUMN IF NOT EXISTS id UUID DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS is_correct BOOLEAN,
  ADD COLUMN IF NOT EXISTS user_answer TEXT,
  ADD COLUMN IF NOT EXISTS attempts INTEGER DEFAULT 1,
  ADD COLUMN IF NOT EXISTS time_spent_seconds INTEGER,
  ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ DEFAULT NOW(),
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_exercise_progress
  ON public.user_exercise_progress(user_id, exercise_id);

CREATE TABLE IF NOT EXISTS public.user_daily_activity (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  activity_date DATE NOT NULL,
  xp_earned INTEGER DEFAULT 0,
  lessons_completed INTEGER DEFAULT 0,
  exercises_completed INTEGER DEFAULT 0,
  time_spent_minutes INTEGER DEFAULT 0,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (user_id, activity_date)
);

ALTER TABLE public.user_daily_activity
  ADD COLUMN IF NOT EXISTS xp_earned INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS lessons_completed INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS exercises_completed INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS time_spent_minutes INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_daily_activity
  ON public.user_daily_activity(user_id, activity_date);

CREATE TABLE IF NOT EXISTS public.vocabulary (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lesson_id UUID,
  word TEXT NOT NULL,
  translation TEXT,
  pronunciation TEXT,
  part_of_speech TEXT,
  example_sentence TEXT,
  audio_url TEXT,
  image_url TEXT,
  difficulty_level TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.vocabulary
  ADD COLUMN IF NOT EXISTS lesson_id UUID,
  ADD COLUMN IF NOT EXISTS word TEXT,
  ADD COLUMN IF NOT EXISTS translation TEXT,
  ADD COLUMN IF NOT EXISTS pronunciation TEXT,
  ADD COLUMN IF NOT EXISTS part_of_speech TEXT,
  ADD COLUMN IF NOT EXISTS example_sentence TEXT,
  ADD COLUMN IF NOT EXISTS audio_url TEXT,
  ADD COLUMN IF NOT EXISTS image_url TEXT,
  ADD COLUMN IF NOT EXISTS difficulty_level TEXT,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_tables
    WHERE schemaname = 'public' AND tablename = 'lessons'
  ) AND NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.vocabulary'::regclass
      AND contype = 'f'
      AND pg_get_constraintdef(oid) LIKE '%lesson_id%lessons%'
  ) THEN
    ALTER TABLE public.vocabulary
      ADD CONSTRAINT vocabulary_lesson_id_fkey
      FOREIGN KEY (lesson_id) REFERENCES public.lessons(id) ON DELETE CASCADE;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.user_vocabulary_mastery (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  vocabulary_id UUID NOT NULL REFERENCES public.vocabulary(id) ON DELETE CASCADE,
  mastery_level INTEGER DEFAULT 0 CHECK (mastery_level >= 0 AND mastery_level <= 5),
  correct_count INTEGER DEFAULT 0,
  incorrect_count INTEGER DEFAULT 0,
  next_review_at TIMESTAMPTZ,
  last_reviewed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (user_id, vocabulary_id)
);

ALTER TABLE public.user_vocabulary_mastery
  ADD COLUMN IF NOT EXISTS mastery_level INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS correct_count INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS incorrect_count INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS next_review_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS last_reviewed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_vocabulary_mastery
  ON public.user_vocabulary_mastery(user_id, vocabulary_id);

ALTER TABLE public.user_lesson_progress ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_exercise_progress ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_daily_activity ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_vocabulary_mastery ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can manage own lesson progress" ON public.user_lesson_progress;
CREATE POLICY "Users can manage own lesson progress"
ON public.user_lesson_progress FOR ALL TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can manage own exercise progress" ON public.user_exercise_progress;
CREATE POLICY "Users can manage own exercise progress"
ON public.user_exercise_progress FOR ALL TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can manage own daily activity" ON public.user_daily_activity;
CREATE POLICY "Users can manage own daily activity"
ON public.user_daily_activity FOR ALL TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can manage own vocabulary mastery" ON public.user_vocabulary_mastery;
CREATE POLICY "Users can manage own vocabulary mastery"
ON public.user_vocabulary_mastery FOR ALL TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

CREATE OR REPLACE FUNCTION public.record_exercise_answer(
  p_exercise_id UUID,
  p_is_correct BOOLEAN,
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
  v_attempts INTEGER;
  v_today DATE := CURRENT_DATE;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Unauthorized'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.exercises WHERE id = p_exercise_id) THEN
    RAISE EXCEPTION 'Exercise not found';
  END IF;

  INSERT INTO public.user_exercise_progress (
    user_id, exercise_id, is_correct, user_answer, attempts,
    time_spent_seconds, completed_at
  )
  VALUES (v_user_id, p_exercise_id, p_is_correct, p_user_answer,
          1, p_time_spent_seconds, NOW())
  ON CONFLICT (user_id, exercise_id)
  DO UPDATE SET
    is_correct = EXCLUDED.is_correct,
    user_answer = EXCLUDED.user_answer,
    attempts = public.user_exercise_progress.attempts + 1,
    time_spent_seconds = COALESCE(EXCLUDED.time_spent_seconds, public.user_exercise_progress.time_spent_seconds),
    completed_at = NOW()
  RETURNING attempts INTO v_attempts;

  INSERT INTO public.user_daily_activity (
    user_id, activity_date, exercises_completed
  )
  VALUES (v_user_id, v_today, 1)
  ON CONFLICT (user_id, activity_date)
  DO UPDATE SET
    exercises_completed = public.user_daily_activity.exercises_completed + 1;

  RETURN jsonb_build_object('attempts', v_attempts, 'isCorrect', p_is_correct);
END;
$$;

REVOKE ALL ON FUNCTION public.record_exercise_answer(UUID, BOOLEAN, TEXT, INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.record_exercise_answer(UUID, BOOLEAN, TEXT, INTEGER) TO authenticated;
