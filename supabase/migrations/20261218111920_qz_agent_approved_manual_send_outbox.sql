ALTER TABLE public.qz_agent_inbox_state ADD COLUMN draft_revision uuid NOT NULL DEFAULT gen_random_uuid(), ADD COLUMN draft_approved_through timestamptz;
CREATE TABLE public.qz_agent_messenger_outbox (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 page_id text NOT NULL CHECK (page_id='1325251320681332'),
 sender_id text NOT NULL CHECK (sender_id ~ '^[0-9]{1,40}$'),
 draft_revision uuid NOT NULL,
 body text NOT NULL CHECK (char_length(btrim(body)) BETWEEN 1 AND 2000),
 status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','sent','rejected','unknown')),
 administrator_id uuid NOT NULL,
 authorized_through timestamptz NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 finished_at timestamptz,
 meta_message_id text,
 meta_code integer,
 UNIQUE (page_id,sender_id,draft_revision),
 CHECK (status<>'sent' OR (meta_message_id IS NOT NULL AND finished_at IS NOT NULL))
);
ALTER TABLE public.qz_agent_messenger_outbox ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.qz_agent_messenger_outbox FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.qz_agent_messenger_outbox TO authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.qz_agent_messenger_outbox TO service_role;
CREATE POLICY qz_outbox_admin_read ON public.qz_agent_messenger_outbox FOR SELECT TO authenticated
 USING ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332');
CREATE INDEX qz_outbox_thread_idx ON public.qz_agent_messenger_outbox(page_id,sender_id,created_at DESC);
CREATE UNIQUE INDEX qz_outbox_inflight_guard ON public.qz_agent_messenger_outbox(page_id,sender_id) WHERE status IN ('pending','unknown');

CREATE FUNCTION public.qz_agent_claim_send(p_sender text,p_revision uuid,p_admin_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE st public.qz_agent_inbox_state; prev public.qz_agent_messenger_outbox; claimed public.qz_agent_messenger_outbox; newest timestamptz; latest_message timestamptz;
BEGIN
 IF p_admin_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.users WHERE id=p_admin_id AND role='admin') THEN RETURN jsonb_build_object('code','SUPER_ADMIN_REQUIRED'); END IF;
 IF p_sender IS NULL OR p_sender !~ '^[0-9]{1,40}$' OR p_revision IS NULL THEN RETURN jsonb_build_object('code','INVALID_INPUT'); END IF;
 SELECT * INTO st FROM public.qz_agent_inbox_state WHERE page_id='1325251320681332' AND sender_id=p_sender FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','DRAFT_NOT_APPROVED'); END IF;
 SELECT * INTO prev FROM public.qz_agent_messenger_outbox WHERE page_id='1325251320681332' AND sender_id=p_sender AND draft_revision=p_revision;
 IF FOUND THEN RETURN jsonb_build_object('code',CASE prev.status WHEN 'sent' THEN 'ALREADY_SENT' WHEN 'rejected' THEN 'ALREADY_REJECTED' ELSE 'SEND_UNCERTAIN' END); END IF;
 IF EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox WHERE page_id='1325251320681332' AND sender_id=p_sender AND status IN ('pending','unknown')) THEN RETURN jsonb_build_object('code','SEND_UNCERTAIN'); END IF;
 IF NOT st.draft_reviewed OR st.draft_revision<>p_revision OR st.draft_approved_through IS NULL THEN RETURN jsonb_build_object('code','DRAFT_NOT_APPROVED'); END IF;
 IF char_length(btrim(st.draft_text))<1 OR char_length(st.draft_text)>2000 THEN RETURN jsonb_build_object('code','TEXT_LENGTH'); END IF;
 SELECT max(received_at),max(message_at) INTO newest,latest_message FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender;
 IF newest IS DISTINCT FROM st.draft_approved_through THEN RETURN jsonb_build_object('code','NEW_MESSAGE'); END IF;
 IF latest_message IS NULL OR latest_message<=now()-interval '24 hours' OR latest_message>now() THEN RETURN jsonb_build_object('code','WINDOW_CLOSED'); END IF;
 INSERT INTO public.qz_agent_messenger_outbox(page_id,sender_id,draft_revision,body,administrator_id,authorized_through)
 VALUES ('1325251320681332',p_sender,p_revision,st.draft_text,p_admin_id,newest) RETURNING * INTO claimed;
 RETURN jsonb_build_object('code','CLAIMED','id',claimed.id,'body',claimed.body);
END; $$;

CREATE FUNCTION public.qz_agent_finish_send(p_id uuid,p_status text,p_meta_message_id text DEFAULT NULL,p_meta_code integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE o public.qz_agent_messenger_outbox;
BEGIN
 IF p_status IS NULL OR p_status NOT IN ('sent','rejected','unknown') OR (p_status='sent' AND (p_meta_message_id IS NULL OR char_length(p_meta_message_id)>500 OR char_length(p_meta_message_id)=0)) THEN RAISE EXCEPTION 'Invalid result'; END IF;
 UPDATE public.qz_agent_messenger_outbox SET status=p_status,finished_at=now(),meta_message_id=CASE WHEN p_status='sent' THEN p_meta_message_id ELSE NULL END,meta_code=p_meta_code
 WHERE id=p_id AND status='pending' RETURNING * INTO o;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','NOT_PENDING'); END IF;
 IF p_status='sent' THEN
   UPDATE public.qz_agent_inbox_state SET draft_text='',draft_reviewed=false,draft_revision=gen_random_uuid(),draft_approved_through=NULL,last_read_received_at=greatest(last_read_received_at,o.authorized_through),updated_at=now()
    WHERE page_id=o.page_id AND sender_id=o.sender_id AND draft_revision=o.draft_revision;
 END IF;
 RETURN jsonb_build_object('code','RECORDED','status',o.status);
END; $$;
REVOKE ALL ON FUNCTION public.qz_agent_claim_send(text,uuid,uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.qz_agent_finish_send(uuid,text,text,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_claim_send(text,uuid,uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.qz_agent_finish_send(uuid,text,text,integer) TO service_role;
CREATE OR REPLACE FUNCTION public.qz_agent_inbox_thread(p_sender text,p_limit integer DEFAULT 60,p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_sender IS NULL OR p_sender !~ '^[0-9]{1,40}$' OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Invalid conversation'; END IF;
 WITH stat AS (
  SELECT count(*) AS total,max(received_at) AS latest_received_at,max(message_at) AS latest_message_at
  FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender
 ), items AS (
  SELECT message_id,message_text,message_at,received_at FROM public.qz_agent_messenger_inbox
  WHERE page_id='1325251320681332' AND sender_id=p_sender
  ORDER BY received_at DESC,message_id DESC LIMIT p_limit OFFSET p_offset
 )
 SELECT jsonb_build_object('total',a.total,'latest_received_at',a.latest_received_at,'latest_message_at',a.latest_message_at,
   'status',CASE WHEN s.status='resolved' AND (s.status_received_at IS NULL OR a.latest_received_at>s.status_received_at) THEN 'open' ELSE coalesce(s.status,'open') END,
   'last_read_received_at',s.last_read_received_at,'draft_text',coalesce(s.draft_text,''),'draft_reviewed',coalesce(s.draft_reviewed,false),'draft_revision',s.draft_revision,'draft_approved_through',s.draft_approved_through,'updated_at',s.updated_at,
   'window_open',coalesce(a.latest_message_at>now()-interval '24 hours' AND a.latest_message_at<=now(),false),
   'outgoing',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.created_at ASC) FROM (SELECT id,body,status,created_at,finished_at FROM public.qz_agent_messenger_outbox WHERE page_id='1325251320681332' AND sender_id=p_sender ORDER BY created_at DESC LIMIT 100) o),'[]'::jsonb),
   'messages',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY received_at ASC,message_id ASC) FROM items i),'[]'::jsonb))
 INTO result FROM stat a LEFT JOIN public.qz_agent_inbox_state s ON s.page_id='1325251320681332' AND s.sender_id=p_sender;
 IF result->>'total'='0' THEN RAISE EXCEPTION 'Conversation unavailable'; END IF;
 RETURN result;
END; $$;

CREATE OR REPLACE FUNCTION public.qz_agent_inbox_update(p_sender text,p_action text,p_value text DEFAULT '',p_seen timestamptz DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE state public.qz_agent_inbox_state; latest_seen timestamptz;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_sender IS NULL OR p_sender !~ '^[0-9]{1,40}$' OR NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender) THEN RAISE EXCEPTION 'Conversation unavailable'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('read','status','save','approve') OR p_value IS NULL OR char_length(p_value)>3000 THEN RAISE EXCEPTION 'Invalid action'; END IF;
 IF p_action IN ('read','status','approve') AND (p_seen IS NULL OR NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender AND received_at=p_seen)) THEN RAISE EXCEPTION 'Refresh conversation first'; END IF;
 IF p_action='status' AND p_value NOT IN ('open','follow_up','resolved') THEN RAISE EXCEPTION 'Invalid status'; END IF;
 IF p_action='approve' THEN
   IF btrim(p_value)='' THEN RAISE EXCEPTION 'Empty draft'; END IF;
   SELECT max(received_at) INTO latest_seen FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender;
   IF latest_seen IS DISTINCT FROM p_seen THEN RAISE EXCEPTION 'New message; refresh before approval'; END IF;
 END IF;
 INSERT INTO public.qz_agent_inbox_state(page_id,sender_id) VALUES('1325251320681332',p_sender) ON CONFLICT DO NOTHING;
 IF p_action='read' THEN
   UPDATE public.qz_agent_inbox_state SET last_read_received_at=greatest(last_read_received_at,p_seen),updated_at=now() WHERE page_id='1325251320681332' AND sender_id=p_sender RETURNING * INTO state;
 ELSIF p_action='status' THEN
   UPDATE public.qz_agent_inbox_state SET status=p_value,status_received_at=p_seen,updated_at=now() WHERE page_id='1325251320681332' AND sender_id=p_sender RETURNING * INTO state;
 ELSE
   UPDATE public.qz_agent_inbox_state SET draft_text=p_value,draft_reviewed=(p_action='approve'),draft_revision=CASE WHEN draft_text=p_value AND draft_reviewed=(p_action='approve') AND draft_approved_through IS NOT DISTINCT FROM CASE WHEN p_action='approve' THEN p_seen ELSE NULL END THEN draft_revision ELSE gen_random_uuid() END,draft_approved_through=CASE WHEN p_action='approve' THEN p_seen ELSE NULL END,updated_at=now() WHERE page_id='1325251320681332' AND sender_id=p_sender RETURNING * INTO state;
 END IF;
 RETURN jsonb_build_object('status',state.status,'last_read_received_at',state.last_read_received_at,'draft_reviewed',state.draft_reviewed,'draft_revision',state.draft_revision,'draft_approved_through',state.draft_approved_through,'updated_at',state.updated_at);
END; $$;
