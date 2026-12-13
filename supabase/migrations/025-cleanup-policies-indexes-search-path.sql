-- Pin the search path for the two legacy SECURITY DEFINER functions.
DO $$
BEGIN
  IF to_regprocedure('public.handle_new_user()') IS NOT NULL THEN
    EXECUTE 'ALTER FUNCTION public.handle_new_user() SET search_path = public, pg_temp';
  END IF;

  IF to_regprocedure('public.add_user_xp(uuid,integer)') IS NOT NULL THEN
    EXECUTE 'ALTER FUNCTION public.add_user_xp(uuid,integer) SET search_path = public, pg_temp';
  END IF;
END $$;

-- Remove broad ALL policies that duplicate the per-operation policies from 002.
DROP POLICY IF EXISTS "Users can manage own lesson progress" ON public.user_lesson_progress;
DROP POLICY IF EXISTS "Users can manage own daily activity" ON public.user_daily_activity;
DROP POLICY IF EXISTS "Users can manage own vocabulary mastery" ON public.user_vocabulary_mastery;

-- Remove the legacy client INSERT policy; writes now go through the verified RPC.
DROP POLICY IF EXISTS "Users can insert own exercise progress" ON public.user_exercise_progress;

-- Single-column indexes are redundant because each table has a unique index
-- whose leading column is user_id.
DROP INDEX IF EXISTS public.idx_user_lesson_progress_user_id;
DROP INDEX IF EXISTS public.idx_user_exercise_progress_user_id;
DROP INDEX IF EXISTS public.idx_user_vocabulary_mastery_user_id;
DROP INDEX IF EXISTS public.idx_user_daily_activity_user_id;

-- Drop the extra standalone unique indexes only when an equivalent table
-- constraint already provides the same uniqueness guarantee. Keep the index
-- if it is the only uniqueness mechanism in a pre-existing schema.
DO $$
DECLARE
  item RECORD;
  normalized_constraint TEXT;
BEGIN
  FOR item IN
    SELECT * FROM (VALUES
      ('user_lesson_progress', 'uq_user_lesson_progress', 'unique(user_id,lesson_id)'),
      ('user_daily_activity', 'uq_user_daily_activity', 'unique(user_id,activity_date)'),
      ('user_vocabulary_mastery', 'uq_user_vocabulary_mastery', 'unique(user_id,vocabulary_id)'),
      ('user_lesson_xp_awards', 'uq_user_lesson_xp_awards', 'unique(user_id,lesson_id)')
    ) AS duplicates(table_name, index_name, expected_constraint)
  LOOP
    IF to_regclass(format('public.%I', item.table_name)) IS NOT NULL
       AND to_regclass(format('public.%I', item.index_name)) IS NOT NULL
       AND EXISTS (
         SELECT 1
         FROM pg_constraint AS constraint_row
         WHERE constraint_row.conrelid = to_regclass(format('public.%I', item.table_name))
           AND constraint_row.contype = 'u'
           AND regexp_replace(
             lower(pg_get_constraintdef(constraint_row.oid)),
             '[[:space:]]', '', 'g'
           ) = item.expected_constraint
       ) THEN
      EXECUTE format('DROP INDEX public.%I', item.index_name);
    END IF;
  END LOOP;
END $$;
