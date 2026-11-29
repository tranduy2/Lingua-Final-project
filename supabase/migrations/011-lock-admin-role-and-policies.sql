-- Centralized admin check. SECURITY DEFINER is needed so RLS cannot hide the role itself.
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = auth.uid()
      AND role = 'admin'
  );
$$;

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

-- Prevent clients from promoting, demoting, or changing any profile role.
-- Only a database/service-role session can change it.
CREATE OR REPLACE FUNCTION public.protect_profile_role()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  jwt_role TEXT := COALESCE(auth.jwt() ->> 'role', '');
BEGIN
  IF NEW.role IS DISTINCT FROM OLD.role THEN
    IF jwt_role = 'service_role' OR current_user IN ('postgres', 'supabase_admin') THEN
      RETURN NEW;
    END IF;

    RAISE EXCEPTION 'Changing profile roles is not allowed';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS protect_profile_role_trigger ON public.profiles;
CREATE TRIGGER protect_profile_role_trigger
BEFORE UPDATE ON public.profiles
FOR EACH ROW
EXECUTE FUNCTION public.protect_profile_role();

-- Remove the overly broad authenticated content policies and replace with admin-only writes.
ALTER TABLE public.exercises ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Authenticated users can insert exercises" ON public.exercises;
DROP POLICY IF EXISTS "Authenticated users can update exercises" ON public.exercises;
DROP POLICY IF EXISTS "Authenticated users can delete exercises" ON public.exercises;

CREATE POLICY "Admins can insert exercises" ON public.exercises
  FOR INSERT TO authenticated
  WITH CHECK (public.is_admin());

CREATE POLICY "Admins can update exercises" ON public.exercises
  FOR UPDATE TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

CREATE POLICY "Admins can delete exercises" ON public.exercises
  FOR DELETE TO authenticated
  USING (public.is_admin());

-- Lock curriculum tables that use the same pattern.
ALTER TABLE public.units ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Authenticated users can insert units" ON public.units;
DROP POLICY IF EXISTS "Authenticated users can update units" ON public.units;
DROP POLICY IF EXISTS "Authenticated users can delete units" ON public.units;

CREATE POLICY "Admins can insert units" ON public.units
  FOR INSERT TO authenticated
  WITH CHECK (public.is_admin());
CREATE POLICY "Admins can update units" ON public.units
  FOR UPDATE TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());
CREATE POLICY "Admins can delete units" ON public.units
  FOR DELETE TO authenticated
  USING (public.is_admin());

ALTER TABLE public.lessons ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Authenticated users can insert lessons" ON public.lessons;
DROP POLICY IF EXISTS "Authenticated users can update lessons" ON public.lessons;
DROP POLICY IF EXISTS "Authenticated users can delete lessons" ON public.lessons;

CREATE POLICY "Admins can insert lessons" ON public.lessons
  FOR INSERT TO authenticated
  WITH CHECK (public.is_admin());
CREATE POLICY "Admins can update lessons" ON public.lessons
  FOR UPDATE TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());
CREATE POLICY "Admins can delete lessons" ON public.lessons
  FOR DELETE TO authenticated
  USING (public.is_admin());

-- Grammar rules are admin-managed when the table exists.
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_tables
    WHERE schemaname = 'public' AND tablename = 'grammar_rules'
  ) THEN
    EXECUTE 'ALTER TABLE public.grammar_rules ENABLE ROW LEVEL SECURITY';
    EXECUTE 'DROP POLICY IF EXISTS "Authenticated users can insert grammar rules" ON public.grammar_rules';
    EXECUTE 'DROP POLICY IF EXISTS "Authenticated users can update grammar rules" ON public.grammar_rules';
    EXECUTE 'DROP POLICY IF EXISTS "Authenticated users can delete grammar rules" ON public.grammar_rules';
    EXECUTE 'CREATE POLICY "Admins can insert grammar rules" ON public.grammar_rules FOR INSERT TO authenticated WITH CHECK (public.is_admin())';
    EXECUTE 'CREATE POLICY "Admins can update grammar rules" ON public.grammar_rules FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin())';
    EXECUTE 'CREATE POLICY "Admins can delete grammar rules" ON public.grammar_rules FOR DELETE TO authenticated USING (public.is_admin())';
  END IF;
END $$;
