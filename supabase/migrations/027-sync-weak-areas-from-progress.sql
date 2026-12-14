CREATE OR REPLACE FUNCTION public.sync_user_weak_areas(p_user_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := COALESCE(p_user_id, auth.uid());
  v_updated INTEGER := 0;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  INSERT INTO public.grammar_rules (id, title, category, explanation)
  VALUES (
    '11111111-1111-1111-1111-111111111111',
    'General Grammar Review',
    'general',
    'Review the correct sentence, explanation, and exercise pattern. Focus on grammar accuracy and word usage.'
  )
  ON CONFLICT (id) DO NOTHING;

  WITH wrong_attempts AS (
    SELECT
      progress.exercise_id,
      progress.user_answer,
      progress.completed_at,
      exercise.grammar_rule_id,
      exercise.question,
      exercise.correct_answer
    FROM public.user_exercise_progress AS progress
    JOIN public.exercises AS exercise
      ON exercise.id = progress.exercise_id
    WHERE progress.user_id = v_user_id
      AND progress.is_correct = FALSE
  ),
  rule_stats AS (
    SELECT
      COALESCE(grammar_rule_id, '11111111-1111-1111-1111-111111111111') AS rule_id,
      COUNT(*)::INTEGER AS error_count,
      MAX(completed_at) AS last_tested_at
    FROM wrong_attempts
    GROUP BY COALESCE(grammar_rule_id, '11111111-1111-1111-1111-111111111111')
  ),
  latest_attempt AS (
    SELECT DISTINCT ON (
      COALESCE(wrong_attempts.grammar_rule_id, '11111111-1111-1111-1111-111111111111')
    )
      COALESCE(wrong_attempts.grammar_rule_id, '11111111-1111-1111-1111-111111111111') AS rule_id,
      wrong_attempts.exercise_id,
      wrong_attempts.question,
      wrong_attempts.user_answer,
      wrong_attempts.correct_answer
    FROM wrong_attempts
    ORDER BY
      COALESCE(wrong_attempts.grammar_rule_id, '11111111-1111-1111-1111-111111111111'),
      wrong_attempts.completed_at DESC
  )
  INSERT INTO public.user_weaknesses (
    user_id,
    grammar_rule_id,
    exercise_id,
    error_count,
    last_tested_at,
    last_question,
    last_user_answer,
    last_correct_answer,
    review_note,
    feedback_source
  )
  SELECT
    v_user_id,
    rule_stats.rule_id,
    latest_attempt.exercise_id,
    rule_stats.error_count,
    rule_stats.last_tested_at,
    latest_attempt.question,
    latest_attempt.user_answer,
    latest_attempt.correct_answer,
    grammar.explanation,
    'rule'
  FROM rule_stats
  JOIN latest_attempt ON latest_attempt.rule_id = rule_stats.rule_id
  JOIN public.grammar_rules AS grammar ON grammar.id = rule_stats.rule_id
  ON CONFLICT (user_id, grammar_rule_id)
  DO UPDATE SET
    exercise_id = EXCLUDED.exercise_id,
    error_count = GREATEST(public.user_weaknesses.error_count, EXCLUDED.error_count),
    last_tested_at = GREATEST(public.user_weaknesses.last_tested_at, EXCLUDED.last_tested_at),
    last_question = EXCLUDED.last_question,
    last_user_answer = EXCLUDED.last_user_answer,
    last_correct_answer = EXCLUDED.last_correct_answer,
    review_note = COALESCE(EXCLUDED.review_note, public.user_weaknesses.review_note);

  GET DIAGNOSTICS v_updated = ROW_COUNT;

  RETURN jsonb_build_object('synced', v_updated);
END;
$$;

REVOKE ALL ON FUNCTION public.sync_user_weak_areas(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_user_weak_areas(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.sync_user_weak_areas_trigger()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.is_correct = FALSE THEN
    PERFORM public.sync_user_weak_areas(NEW.user_id);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS sync_weak_areas_after_exercise_progress ON public.user_exercise_progress;
CREATE TRIGGER sync_weak_areas_after_exercise_progress
AFTER INSERT OR UPDATE OF is_correct, user_answer
ON public.user_exercise_progress
FOR EACH ROW
EXECUTE FUNCTION public.sync_user_weak_areas_trigger();

DO $$
DECLARE
  v_user_id UUID;
BEGIN
  FOR v_user_id IN
    SELECT DISTINCT user_id
    FROM public.user_exercise_progress
    WHERE is_correct = FALSE
  LOOP
    PERFORM public.sync_user_weak_areas(v_user_id);
  END LOOP;
END;
$$;
