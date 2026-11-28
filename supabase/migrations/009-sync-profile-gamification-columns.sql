ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS longest_streak INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS current_streak INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_activity_date DATE,
  ADD COLUMN IF NOT EXISTS total_xp INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

UPDATE public.profiles
SET
  longest_streak = COALESCE(longest_streak, 0),
  current_streak = COALESCE(current_streak, 0),
  total_xp = COALESCE(total_xp, 0),
  updated_at = COALESCE(updated_at, NOW())
WHERE longest_streak IS NULL
   OR current_streak IS NULL
   OR total_xp IS NULL
   OR updated_at IS NULL;

ALTER TABLE public.profiles
  ALTER COLUMN longest_streak SET DEFAULT 0,
  ALTER COLUMN current_streak SET DEFAULT 0,
  ALTER COLUMN total_xp SET DEFAULT 0;
