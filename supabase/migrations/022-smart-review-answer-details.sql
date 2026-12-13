ALTER TABLE public.user_weaknesses
  ADD COLUMN IF NOT EXISTS last_question TEXT,
  ADD COLUMN IF NOT EXISTS last_user_answer TEXT,
  ADD COLUMN IF NOT EXISTS last_correct_answer TEXT,
  ADD COLUMN IF NOT EXISTS review_note TEXT,
  ADD COLUMN IF NOT EXISTS feedback_source TEXT DEFAULT 'rule';

-- Enrich existing weakness records from their latest wrong exercise attempt.
UPDATE public.user_weaknesses AS uw
SET last_question = COALESCE(uw.last_question, ex.question),
    last_correct_answer = COALESCE(uw.last_correct_answer, ex.correct_answer),
    review_note = COALESCE(uw.review_note, gr.explanation),
    feedback_source = COALESCE(uw.feedback_source, 'rule')
FROM public.exercises AS ex
LEFT JOIN public.grammar_rules AS gr ON gr.id = ex.grammar_rule_id
WHERE ex.id = uw.exercise_id
  AND (uw.last_question IS NULL OR uw.last_correct_answer IS NULL OR uw.review_note IS NULL);

UPDATE public.user_weaknesses AS uw
SET last_user_answer = (
  SELECT uep.user_answer
  FROM public.user_exercise_progress AS uep
  WHERE uep.user_id = uw.user_id
    AND uep.exercise_id = uw.exercise_id
    AND uep.is_correct = FALSE
  ORDER BY uep.completed_at DESC NULLS LAST
  LIMIT 1
)
WHERE uw.last_user_answer IS NULL
  AND uw.exercise_id IS NOT NULL;

DROP FUNCTION IF EXISTS public.get_adaptive_review();
DROP FUNCTION IF EXISTS public.record_user_weakness(UUID, UUID);

CREATE FUNCTION public.record_user_weakness(
  p_grammar_rule_id UUID DEFAULT NULL,
  p_exercise_id UUID DEFAULT NULL,
  p_question TEXT DEFAULT NULL,
  p_user_answer TEXT DEFAULT NULL,
  p_correct_answer TEXT DEFAULT NULL,
  p_review_note TEXT DEFAULT NULL,
  p_feedback_source TEXT DEFAULT 'rule'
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
    user_id, grammar_rule_id, exercise_id, error_count, last_tested_at,
    last_question, last_user_answer, last_correct_answer, review_note, feedback_source
  )
  VALUES (
    v_user_id, v_rule_id, p_exercise_id, 1, NOW(),
    p_question, p_user_answer, p_correct_answer, p_review_note,
    COALESCE(NULLIF(p_feedback_source, ''), 'rule')
  )
  ON CONFLICT (user_id, grammar_rule_id)
  DO UPDATE SET
    exercise_id = COALESCE(EXCLUDED.exercise_id, public.user_weaknesses.exercise_id),
    error_count = public.user_weaknesses.error_count + 1,
    last_tested_at = NOW(),
    last_question = COALESCE(EXCLUDED.last_question, public.user_weaknesses.last_question),
    last_user_answer = COALESCE(EXCLUDED.last_user_answer, public.user_weaknesses.last_user_answer),
    last_correct_answer = COALESCE(EXCLUDED.last_correct_answer, public.user_weaknesses.last_correct_answer),
    review_note = COALESCE(EXCLUDED.review_note, public.user_weaknesses.review_note),
    feedback_source = COALESCE(EXCLUDED.feedback_source, public.user_weaknesses.feedback_source)
  RETURNING id, error_count INTO v_id, v_error_count;

  RETURN jsonb_build_object('id', v_id, 'error_count', v_error_count);
END;
$$;

CREATE FUNCTION public.get_adaptive_review()
RETURNS TABLE (
  id UUID,
  grammar_rule_id UUID,
  error_count INTEGER,
  last_tested_at TIMESTAMPTZ,
  title TEXT,
  explanation TEXT,
  category TEXT,
  question TEXT,
  user_answer TEXT,
  correct_answer TEXT,
  review_note TEXT,
  feedback_source TEXT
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
    COALESCE(NULLIF(BTRIM(gr.title), ''), 'Grammar review'),
    COALESCE(NULLIF(BTRIM(gr.explanation), ''), 'Review this grammar rule and complete the related exercises again.'),
    COALESCE(NULLIF(BTRIM(gr.category), ''), 'grammar'),
    uw.last_question,
    uw.last_user_answer,
    uw.last_correct_answer,
    uw.review_note,
    COALESCE(uw.feedback_source, 'rule')
  FROM public.user_weaknesses AS uw
  JOIN public.grammar_rules AS gr ON gr.id = uw.grammar_rule_id
  WHERE uw.user_id = auth.uid()
  ORDER BY uw.error_count DESC, uw.last_tested_at DESC
  LIMIT 20;
$$;

REVOKE ALL ON FUNCTION public.record_user_weakness(UUID, UUID, TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.record_user_weakness(UUID, UUID, TEXT, TEXT, TEXT, TEXT, TEXT) TO authenticated;
REVOKE ALL ON FUNCTION public.get_adaptive_review() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_adaptive_review() TO authenticated;
