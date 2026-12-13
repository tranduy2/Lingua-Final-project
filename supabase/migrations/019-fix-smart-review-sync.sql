-- Synchronize and harden Smart Review.
ALTER TABLE public.grammar_rules
  ADD COLUMN IF NOT EXISTS category TEXT DEFAULT 'grammar',
  ADD COLUMN IF NOT EXISTS title TEXT,
  ADD COLUMN IF NOT EXISTS explanation TEXT;

UPDATE public.grammar_rules
SET category = COALESCE(NULLIF(BTRIM(category), ''), 'grammar'),
    title = COALESCE(NULLIF(BTRIM(title), ''), 'Grammar review'),
    explanation = COALESCE(NULLIF(BTRIM(explanation), ''), 'Review this grammar rule and complete the related exercises again.')
WHERE category IS NULL
   OR BTRIM(COALESCE(category, '')) = ''
   OR title IS NULL
   OR BTRIM(COALESCE(title, '')) = ''
   OR explanation IS NULL
   OR BTRIM(COALESCE(explanation, '')) = '';

ALTER TABLE public.exercises
  ADD COLUMN IF NOT EXISTS grammar_rule_id UUID;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.exercises'::regclass
      AND contype = 'f'
      AND pg_get_constraintdef(oid) LIKE '%grammar_rule_id%grammar_rules%'
  ) THEN
    ALTER TABLE public.exercises
      ADD CONSTRAINT exercises_grammar_rule_id_fkey
      FOREIGN KEY (grammar_rule_id) REFERENCES public.grammar_rules(id) ON DELETE SET NULL;
  END IF;
END $$;

ALTER TABLE public.user_weaknesses
  ADD COLUMN IF NOT EXISTS exercise_id UUID;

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

DROP FUNCTION IF EXISTS public.get_adaptive_review();

CREATE FUNCTION public.get_adaptive_review()
RETURNS TABLE (
  id UUID,
  grammar_rule_id UUID,
  error_count INTEGER,
  last_tested_at TIMESTAMPTZ,
  title TEXT,
  explanation TEXT,
  category TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    uw.id,
    uw.grammar_rule_id,
    uw.error_count,
    uw.last_tested_at,
    COALESCE(NULLIF(BTRIM(gr.title), ''), 'Grammar review') AS title,
    COALESCE(NULLIF(BTRIM(gr.explanation), ''), 'Review this grammar rule and complete the related exercises again.') AS explanation,
    COALESCE(NULLIF(BTRIM(gr.category), ''), 'grammar') AS category
  FROM public.user_weaknesses uw
  JOIN public.grammar_rules gr ON gr.id = uw.grammar_rule_id
  WHERE uw.user_id = auth.uid()
  ORDER BY uw.error_count DESC, uw.last_tested_at DESC
  LIMIT 20;
$$;

REVOKE ALL ON FUNCTION public.get_adaptive_review() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_adaptive_review() TO authenticated;
