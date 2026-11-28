-- Allow signed-in users to read leaderboard profile fields.
-- The application selects only public leaderboard fields, not email or preferences.
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Authenticated users can view leaderboard profiles" ON public.profiles;
CREATE POLICY "Authenticated users can view leaderboard profiles"
ON public.profiles FOR SELECT
TO authenticated
USING (true);
