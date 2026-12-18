CREATE TABLE public.qz_agent_draft_usage (
  usage_day date PRIMARY KEY,
  attempts integer NOT NULL CHECK (attempts BETWEEN 1 AND 10)
);
ALTER TABLE public.qz_agent_draft_usage ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.qz_agent_draft_usage FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.qz_agent_draft_usage TO service_role;
CREATE FUNCTION public.qz_agent_reserve_draft() RETURNS integer
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE n integer;
BEGIN
  INSERT INTO public.qz_agent_draft_usage AS u (usage_day, attempts)
  VALUES ((now() AT TIME ZONE 'UTC')::date, 1)
  ON CONFLICT (usage_day) DO UPDATE SET attempts = u.attempts + 1
  WHERE u.attempts < 10
  RETURNING attempts INTO n;
  RETURN n;
END;
$$;
REVOKE ALL ON FUNCTION public.qz_agent_reserve_draft() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_reserve_draft() TO service_role;