-- Remove inherited/default client execution from every SECURITY DEFINER function
-- in public. Trigger functions remain usable by their triggers; clients cannot
-- invoke them directly.
DO $$
DECLARE
  function_signature TEXT;
BEGIN
  FOR function_signature IN
    SELECT format(
      '%I.%I(%s)',
      n.nspname,
      p.proname,
      pg_get_function_identity_arguments(p.oid)
    )
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prosecdef
  LOOP
    EXECUTE format(
      'REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated',
      function_signature
    );
  END LOOP;
END $$;

-- Only application RPCs that validate auth.uid() are executable by signed-in users.
DO $$
BEGIN
  IF to_regprocedure('public.is_admin()') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated';
  END IF;

  IF to_regprocedure('public.complete_lesson(uuid,integer)') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.complete_lesson(uuid,integer) TO authenticated';
  END IF;

  IF to_regprocedure('public.record_exercise_answer(uuid,boolean,text,integer)') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.record_exercise_answer(uuid,boolean,text,integer) TO authenticated';
  END IF;

  IF to_regprocedure('public.record_user_weakness(uuid,uuid,text,text,text,text,text)') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.record_user_weakness(uuid,uuid,text,text,text,text,text) TO authenticated';
  END IF;

  IF to_regprocedure('public.get_adaptive_review()') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_adaptive_review() TO authenticated';
  END IF;

  IF to_regprocedure('public.get_leaderboard()') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_leaderboard() TO authenticated';
  END IF;

  IF to_regprocedure('public.get_user_hearts()') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.get_user_hearts() TO authenticated';
  END IF;

  IF to_regprocedure('public.consume_user_heart()') IS NOT NULL THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION public.consume_user_heart() TO authenticated';
  END IF;
END $$;
