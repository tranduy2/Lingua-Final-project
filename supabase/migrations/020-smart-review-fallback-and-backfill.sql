-- Fallback rule for exercises that do not explicitly map to a grammar rule.
INSERT INTO public.grammar_rules (
  id,
  title,
  category,
  explanation
)
VALUES (
  '11111111-1111-1111-1111-111111111111',
  'General Grammar Review',
  'general',
  'Review the correct sentence, explanation, and exercise pattern. Focus on grammar accuracy and word usage.'
)
ON CONFLICT (id) DO UPDATE SET
  title = EXCLUDED.title,
  category = EXCLUDED.category,
  explanation = EXCLUDED.explanation;

-- Assign existing unclassified exercises to the fallback rule.
ALTER TABLE public.exercises
  ADD COLUMN IF NOT EXISTS grammar_rule_id UUID;

UPDATE public.exercises
SET grammar_rule_id = '11111111-1111-1111-1111-111111111111'
WHERE grammar_rule_id IS NULL;

-- Backfill historical wrong answers from exercise progress.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'user_exercise_progress'
  ) THEN
    INSERT INTO public.user_weaknesses (
      user_id,
      grammar_rule_id,
      exercise_id,
      error_count,
      last_tested_at
    )
    SELECT
      uep.user_id,
      '11111111-1111-1111-1111-111111111111',
      (ARRAY_AGG(uep.exercise_id ORDER BY uep.completed_at DESC NULLS LAST))[1],
      GREATEST(COUNT(*) FILTER (WHERE uep.is_correct = false), 1),
      MAX(COALESCE(uep.completed_at, NOW()))
    FROM public.user_exercise_progress uep
    WHERE uep.is_correct = false
    GROUP BY uep.user_id
    ON CONFLICT (user_id, grammar_rule_id)
    DO UPDATE SET
      exercise_id = COALESCE(EXCLUDED.exercise_id, public.user_weaknesses.exercise_id),
      error_count = GREATEST(public.user_weaknesses.error_count, EXCLUDED.error_count),
      last_tested_at = GREATEST(public.user_weaknesses.last_tested_at, EXCLUDED.last_tested_at);
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.record_user_weakness(
  p_grammar_rule_id UUID DEFAULT NULL,
  p_exercise_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_rule_id UUID := COALESCE(p_grammar_rule_id, '11111111-1111-1111-1111-111111111111');
  v_id UUID;
  v_error_count INTEGER;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  INSERT INTO public.grammar_rules (id, title, category, explanation)
  VALUES (
    v_rule_id,
    'General Grammar Review',
    'general',
    'Review the correct sentence, explanation, and exercise pattern. Focus on grammar accuracy and word usage.'
  )
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.user_weaknesses (
    user_id, grammar_rule_id, exercise_id, error_count, last_tested_at
  )
  VALUES (v_user_id, v_rule_id, p_exercise_id, 1, NOW())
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
