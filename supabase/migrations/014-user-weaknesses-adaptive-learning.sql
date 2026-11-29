CREATE TABLE IF NOT EXISTS public.user_weaknesses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  grammar_rule_id UUID NOT NULL REFERENCES public.grammar_rules(id) ON DELETE CASCADE,
  exercise_id UUID REFERENCES public.exercises(id) ON DELETE SET NULL,
  error_count INTEGER NOT NULL DEFAULT 1 CHECK (error_count >= 0),
  last_tested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.user_weaknesses
  ADD COLUMN IF NOT EXISTS id UUID DEFAULT gen_random_uuid(),
  ADD COLUMN IF NOT EXISTS exercise_id UUID REFERENCES public.exercises(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS error_count INTEGER DEFAULT 1,
  ADD COLUMN IF NOT EXISTS last_tested_at TIMESTAMPTZ DEFAULT NOW(),
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

UPDATE public.user_weaknesses
SET error_count = COALESCE(error_count, 1),
    last_tested_at = COALESCE(last_tested_at, NOW()),
    created_at = COALESCE(created_at, NOW())
WHERE error_count IS NULL
   OR last_tested_at IS NULL
   OR created_at IS NULL;

ALTER TABLE public.user_weaknesses
  ALTER COLUMN error_count SET DEFAULT 1,
  ALTER COLUMN error_count SET NOT NULL,
  ALTER COLUMN last_tested_at SET DEFAULT NOW(),
  ALTER COLUMN last_tested_at SET NOT NULL,
  ALTER COLUMN created_at SET DEFAULT NOW(),
  ALTER COLUMN created_at SET NOT NULL;

UPDATE public.user_weaknesses
SET id = gen_random_uuid()
WHERE id IS NULL;

ALTER TABLE public.user_weaknesses
  ALTER COLUMN id SET DEFAULT gen_random_uuid(),
  ALTER COLUMN id SET NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.user_weaknesses'::regclass
      AND contype = 'p'
  ) THEN
    ALTER TABLE public.user_weaknesses ADD PRIMARY KEY (id);
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS uq_user_weaknesses_user_rule
  ON public.user_weaknesses(user_id, grammar_rule_id);

CREATE INDEX IF NOT EXISTS idx_user_weaknesses_user_errors
  ON public.user_weaknesses(user_id, error_count DESC, last_tested_at DESC);

ALTER TABLE public.user_weaknesses ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view own weaknesses" ON public.user_weaknesses;
CREATE POLICY "Users can view own weaknesses"
ON public.user_weaknesses FOR SELECT TO authenticated
USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can insert own weaknesses" ON public.user_weaknesses;
CREATE POLICY "Users can insert own weaknesses"
ON public.user_weaknesses FOR INSERT TO authenticated
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update own weaknesses" ON public.user_weaknesses;
CREATE POLICY "Users can update own weaknesses"
ON public.user_weaknesses FOR UPDATE TO authenticated
USING (auth.uid() = user_id)
WITH CHECK (auth.uid() = user_id);

CREATE OR REPLACE FUNCTION public.record_user_weakness(
  p_grammar_rule_id UUID,
  p_exercise_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_id UUID;
  v_error_count INTEGER;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.grammar_rules WHERE id = p_grammar_rule_id
  ) THEN
    RAISE EXCEPTION 'Grammar rule not found';
  END IF;

  INSERT INTO public.user_weaknesses (
    user_id, grammar_rule_id, exercise_id, error_count, last_tested_at
  )
  VALUES (v_user_id, p_grammar_rule_id, p_exercise_id, 1, NOW())
  ON CONFLICT (user_id, grammar_rule_id)
  DO UPDATE SET
    exercise_id = COALESCE(EXCLUDED.exercise_id, public.user_weaknesses.exercise_id),
    error_count = public.user_weaknesses.error_count + 1,
    last_tested_at = NOW()
  RETURNING id, error_count INTO v_id, v_error_count;

  RETURN jsonb_build_object('id', v_id, 'error_count', v_error_count);
END;
$$;

REVOKE ALL ON FUNCTION public.record_user_weakness(UUID, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.record_user_weakness(UUID, UUID) TO authenticated;

ALTER TABLE public.grammar_rules
  ADD COLUMN IF NOT EXISTS category TEXT DEFAULT 'grammar';

UPDATE public.grammar_rules
SET category = 'grammar'
WHERE category IS NULL;

ALTER TABLE public.grammar_rules
  ALTER COLUMN category SET DEFAULT 'grammar';

CREATE OR REPLACE FUNCTION public.get_adaptive_review()
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(jsonb_agg(review_row ORDER BY (review_row->>'error_count')::INTEGER DESC), '[]'::jsonb)
  FROM (
    SELECT jsonb_build_object(
      'id', uw.id,
      'grammar_rule_id', uw.grammar_rule_id,
      'error_count', uw.error_count,
      'last_tested_at', uw.last_tested_at,
      'title', gr.title,
      'explanation', gr.explanation,
      'category', gr.category
    ) AS review_row
    FROM public.user_weaknesses uw
    JOIN public.grammar_rules gr ON gr.id = uw.grammar_rule_id
    WHERE uw.user_id = auth.uid()
    ORDER BY uw.error_count DESC, uw.last_tested_at DESC
    LIMIT 20
  ) ranked;
$$;

REVOKE ALL ON FUNCTION public.get_adaptive_review() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_adaptive_review() TO authenticated;
