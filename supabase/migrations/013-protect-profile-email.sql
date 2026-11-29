-- Hide profile email from the browser-facing leaderboard.
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
REVOKE SELECT ON public.profiles FROM anon;
GRANT SELECT ON public.profiles TO authenticated;

DROP POLICY IF EXISTS "Authenticated users can view leaderboard profiles" ON public.profiles;
DROP POLICY IF EXISTS "Users can view own profile" ON public.profiles;
CREATE POLICY "Users can view own profile"
ON public.profiles FOR SELECT
TO authenticated
USING (auth.uid() = id);

CREATE OR REPLACE FUNCTION public.get_leaderboard()
RETURNS TABLE (
  id UUID,
  display_name TEXT,
  total_xp INTEGER,
  current_streak INTEGER
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    p.id,
    ('User-' || substring(p.id::text FROM 1 FOR 8))::TEXT AS display_name,
    COALESCE(p.total_xp, 0)::INTEGER AS total_xp,
    COALESCE(p.current_streak, 0)::INTEGER AS current_streak
  FROM public.profiles p
  ORDER BY COALESCE(p.total_xp, 0) DESC, p.id
  LIMIT 100;
$$;

REVOKE ALL ON FUNCTION public.get_leaderboard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_leaderboard() TO authenticated;

-- Explicitly remove email from leaderboard exposure. The RPC never selects or returns it.
