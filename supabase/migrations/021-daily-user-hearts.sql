ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS hearts INTEGER NOT NULL DEFAULT 5,
  ADD COLUMN IF NOT EXISTS hearts_reset_date DATE NOT NULL DEFAULT CURRENT_DATE;

UPDATE public.profiles
SET hearts = 5,
    hearts_reset_date = CURRENT_DATE
WHERE hearts_reset_date IS NULL
   OR hearts_reset_date < CURRENT_DATE
   OR hearts IS NULL;

CREATE OR REPLACE FUNCTION public.get_user_hearts()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_hearts INTEGER;
  v_reset_date DATE;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  INSERT INTO public.profiles (id, hearts, hearts_reset_date)
  VALUES (v_user_id, 5, CURRENT_DATE)
  ON CONFLICT (id) DO NOTHING;

  SELECT p.hearts, p.hearts_reset_date
  INTO v_hearts, v_reset_date
  FROM public.profiles
  AS p
  WHERE id = v_user_id
  FOR UPDATE;

  IF v_reset_date IS DISTINCT FROM CURRENT_DATE THEN
    UPDATE public.profiles
    SET hearts = 5,
        hearts_reset_date = CURRENT_DATE,
        updated_at = NOW()
    WHERE id = v_user_id
    RETURNING hearts INTO v_hearts;
  END IF;

  RETURN COALESCE(v_hearts, 5);
END;
$$;

CREATE OR REPLACE FUNCTION public.consume_user_heart()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_hearts INTEGER;
  v_reset_date DATE;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;

  INSERT INTO public.profiles (id, hearts, hearts_reset_date)
  VALUES (v_user_id, 5, CURRENT_DATE)
  ON CONFLICT (id) DO NOTHING;

  SELECT p.hearts, p.hearts_reset_date
  INTO v_hearts, v_reset_date
  FROM public.profiles AS p
  WHERE p.id = v_user_id
  FOR UPDATE;

  IF v_reset_date IS DISTINCT FROM CURRENT_DATE THEN
    v_hearts := 5;
  END IF;

  UPDATE public.profiles
  SET hearts = GREATEST(COALESCE(v_hearts, 5) - 1, 0),
      hearts_reset_date = CURRENT_DATE,
      updated_at = NOW()
  WHERE id = v_user_id
  RETURNING hearts INTO v_hearts;

  RETURN v_hearts;
END;
$$;

REVOKE ALL ON FUNCTION public.get_user_hearts() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.consume_user_heart() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_user_hearts() TO authenticated;
GRANT EXECUTE ON FUNCTION public.consume_user_heart() TO authenticated;
