ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS display_name TEXT;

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
    COALESCE(NULLIF(BTRIM(p.display_name), ''), 'Anonymous')::TEXT AS display_name,
    COALESCE(p.total_xp, 0)::INTEGER AS total_xp,
    COALESCE(p.current_streak, 0)::INTEGER AS current_streak
  FROM public.profiles p
  ORDER BY COALESCE(p.total_xp, 0) DESC, p.id
  LIMIT 100;
$$;

REVOKE ALL ON FUNCTION public.get_leaderboard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_leaderboard() TO authenticated;
