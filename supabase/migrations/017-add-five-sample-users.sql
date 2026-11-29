ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS display_name TEXT,
  ADD COLUMN IF NOT EXISTS total_xp INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS current_streak INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS longest_streak INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_activity_date DATE,
  ADD COLUMN IF NOT EXISTS current_level TEXT DEFAULT 'A1',
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

WITH sample_users AS (
  SELECT * FROM (VALUES
    ('Minh Pham', 'minh.pham@lingua.democom', 1850, 10, 'B1'),
    ('Lan Nguyen', 'lan.nguyen@lingua.demo', 1650, 9, 'B1'),
    ('Lucas Chen', 'lucas.chen@lingua.demo', 980, 6, 'A2'),
    ('Ava Tran', 'ava.tran@lingua.demo', 620, 4, 'A2'),
    ('Noah Le', 'noah.le@lingua.demo', 320, 2, 'A1')
  ) AS s(display_name, email, total_xp, current_streak, current_level)
),
matching_users AS (
  SELECT u.id, s.*
  FROM auth.users u
  JOIN sample_users s ON lower(u.email) = lower(s.email)
)
INSERT INTO public.profiles (
  id, email, display_name, total_xp, current_streak,
  longest_streak, last_activity_date, current_level, updated_at
)
SELECT
  id,
  email,
  display_name,
  total_xp,
  current_streak,
  current_streak,
  CURRENT_DATE,
  current_level,
  NOW()
FROM matching_users
ON CONFLICT (id) DO UPDATE SET
  email = EXCLUDED.email,
  display_name = EXCLUDED.display_name,
  total_xp = EXCLUDED.total_xp,
  current_streak = EXCLUDED.current_streak,
  longest_streak = GREATEST(public.profiles.longest_streak, EXCLUDED.longest_streak),
  last_activity_date = EXCLUDED.last_activity_date,
  current_level = EXCLUDED.current_level,
  updated_at = NOW();

