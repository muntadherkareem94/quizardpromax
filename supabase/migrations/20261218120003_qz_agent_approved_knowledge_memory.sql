CREATE TABLE public.qz_agent_knowledge (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 scope text NOT NULL CHECK (char_length(scope) BETWEEN 1 AND 100),
 question text NOT NULL CHECK (char_length(question) BETWEEN 3 AND 240),
 aliases text[] NOT NULL DEFAULT '{}' CHECK (cardinality(aliases)<=6),
 match_keys text[] NOT NULL CHECK (cardinality(match_keys) BETWEEN 1 AND 7),
 canonical_key text NOT NULL CHECK (char_length(canonical_key) BETWEEN 3 AND 240),
 answer text NOT NULL CHECK (char_length(answer) BETWEEN 3 AND 1200),
 enabled boolean NOT NULL DEFAULT true,
 revision uuid NOT NULL DEFAULT gen_random_uuid(),
 approved_by uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK (match_keys[1]=canonical_key)
);
CREATE UNIQUE INDEX qz_agent_knowledge_active_key ON public.qz_agent_knowledge(scope,canonical_key) WHERE enabled;
CREATE INDEX qz_agent_knowledge_scope_enabled ON public.qz_agent_knowledge(scope,enabled,updated_at DESC);
ALTER TABLE public.qz_agent_knowledge ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.qz_agent_knowledge FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.qz_agent_knowledge TO service_role;
COMMENT ON TABLE public.qz_agent_knowledge IS 'Explicitly approved, anonymized general FAQs; never stores customer ids or automatically ingests conversations. Service-only access through the admin-checked draft function.';
