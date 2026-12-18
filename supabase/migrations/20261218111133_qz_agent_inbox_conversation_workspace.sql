CREATE TABLE public.qz_agent_inbox_state (
  page_id text NOT NULL CHECK (page_id='1325251320681332'),
  sender_id text NOT NULL CHECK (sender_id ~ '^[0-9]{1,40}$'),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','follow_up','resolved')),
  status_received_at timestamptz,
  last_read_received_at timestamptz,
  draft_text text NOT NULL DEFAULT '' CHECK (char_length(draft_text)<=3000),
  draft_reviewed boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(page_id,sender_id),
  CHECK (NOT draft_reviewed OR char_length(btrim(draft_text))>0)
);
ALTER TABLE public.qz_agent_inbox_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.qz_agent_inbox_state FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.qz_agent_inbox_state TO authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.qz_agent_inbox_state TO service_role;
CREATE POLICY qz_inbox_state_admin_read ON public.qz_agent_inbox_state FOR SELECT TO authenticated
 USING ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332');
CREATE POLICY qz_inbox_state_admin_create ON public.qz_agent_inbox_state FOR INSERT TO authenticated
 WITH CHECK ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332'
 AND EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox i WHERE i.page_id=qz_agent_inbox_state.page_id AND i.sender_id=qz_agent_inbox_state.sender_id));
CREATE POLICY qz_inbox_state_admin_edit ON public.qz_agent_inbox_state FOR UPDATE TO authenticated
 USING ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332')
 WITH CHECK ((SELECT public.qz_is_super_admin()) AND page_id='1325251320681332'
 AND EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox i WHERE i.page_id=qz_agent_inbox_state.page_id AND i.sender_id=qz_agent_inbox_state.sender_id));
CREATE INDEX qz_agent_inbox_thread_idx ON public.qz_agent_messenger_inbox(page_id,sender_id,received_at DESC,message_id DESC);

CREATE FUNCTION public.qz_agent_inbox_list(p_filter text DEFAULT 'all',p_search text DEFAULT '',p_limit integer DEFAULT 40,p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO '' AS $$
DECLARE result jsonb;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_filter IS NULL OR p_filter NOT IN ('all','unread','open','follow_up','resolved') OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset<0 OR coalesce(char_length(p_search),0)>120 THEN RAISE EXCEPTION 'Invalid filter'; END IF;
 WITH latest AS (
  SELECT DISTINCT ON(i.sender_id) i.sender_id,i.received_at,i.message_at,left(i.message_text,180) AS preview
  FROM public.qz_agent_messenger_inbox i WHERE i.page_id='1325251320681332'
  ORDER BY i.sender_id,i.received_at DESC,i.message_id DESC
 ), grouped AS MATERIALIZED (
  SELECT i.sender_id,count(*) AS message_count,
     count(*) FILTER(WHERE s.last_read_received_at IS NULL OR i.received_at>s.last_read_received_at) AS unread_count
  FROM public.qz_agent_messenger_inbox i
  LEFT JOIN public.qz_agent_inbox_state s ON s.page_id=i.page_id AND s.sender_id=i.sender_id
  WHERE i.page_id='1325251320681332' GROUP BY i.sender_id
 ), all_threads AS MATERIALIZED (
  SELECT l.sender_id,l.received_at,l.message_at,l.preview,g.message_count,g.unread_count,
     CASE WHEN s.status='resolved' AND (s.status_received_at IS NULL OR l.received_at>s.status_received_at) THEN 'open' ELSE coalesce(s.status,'open') END AS status,
     coalesce(s.draft_text<>'',false) AS has_draft
  FROM latest l JOIN grouped g USING(sender_id)
  LEFT JOIN public.qz_agent_inbox_state s ON s.page_id='1325251320681332' AND s.sender_id=l.sender_id
 ), filtered AS MATERIALIZED (
  SELECT * FROM all_threads t WHERE (p_filter='all' OR (p_filter='unread' AND t.unread_count>0) OR t.status=p_filter)
  AND (coalesce(btrim(p_search),'')='' OR position(lower(btrim(p_search)) IN lower(t.preview))>0 OR position(btrim(p_search) IN t.sender_id)>0)
 ), paged AS (
  SELECT * FROM filtered ORDER BY received_at DESC,sender_id DESC LIMIT p_limit OFFSET p_offset
 )
 SELECT jsonb_build_object('total',(SELECT count(*) FROM filtered),
  'summary',(SELECT jsonb_build_object('conversations',count(*),'unread',count(*) FILTER(WHERE unread_count>0),'open',count(*) FILTER(WHERE status='open'),'follow_up',count(*) FILTER(WHERE status='follow_up'),'resolved',count(*) FILTER(WHERE status='resolved')) FROM all_threads),
  'conversations',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY received_at DESC,sender_id DESC) FROM paged p),'[]'::jsonb)) INTO result;
 RETURN result;
END; $$;

CREATE FUNCTION public.qz_agent_inbox_thread(p_sender text,p_limit integer DEFAULT 60,p_offset integer DEFAULT 0)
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
   'last_read_received_at',s.last_read_received_at,'draft_text',coalesce(s.draft_text,''),'draft_reviewed',coalesce(s.draft_reviewed,false),'updated_at',s.updated_at,
   'messages',coalesce((SELECT jsonb_agg(to_jsonb(i) ORDER BY received_at ASC,message_id ASC) FROM items i),'[]'::jsonb))
 INTO result FROM stat a LEFT JOIN public.qz_agent_inbox_state s ON s.page_id='1325251320681332' AND s.sender_id=p_sender;
 IF result->>'total'='0' THEN RAISE EXCEPTION 'Conversation unavailable'; END IF;
 RETURN result;
END; $$;

CREATE FUNCTION public.qz_agent_inbox_update(p_sender text,p_action text,p_value text DEFAULT '',p_seen timestamptz DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path TO '' AS $$
DECLARE state public.qz_agent_inbox_state;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_sender IS NULL OR p_sender !~ '^[0-9]{1,40}$' OR NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender) THEN RAISE EXCEPTION 'Conversation unavailable'; END IF;
 IF p_action IS NULL OR p_action NOT IN ('read','status','save','approve') OR p_value IS NULL OR char_length(p_value)>3000 THEN RAISE EXCEPTION 'Invalid action'; END IF;
 IF p_action IN ('read','status') AND (p_seen IS NULL OR NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id='1325251320681332' AND sender_id=p_sender AND received_at=p_seen)) THEN RAISE EXCEPTION 'Refresh conversation first'; END IF;
 IF p_action='status' AND p_value NOT IN ('open','follow_up','resolved') THEN RAISE EXCEPTION 'Invalid status'; END IF;
 IF p_action='approve' AND btrim(p_value)='' THEN RAISE EXCEPTION 'Empty draft'; END IF;
 INSERT INTO public.qz_agent_inbox_state(page_id,sender_id) VALUES('1325251320681332',p_sender) ON CONFLICT DO NOTHING;
 IF p_action='read' THEN
   UPDATE public.qz_agent_inbox_state SET last_read_received_at=greatest(last_read_received_at,p_seen),updated_at=now() WHERE page_id='1325251320681332' AND sender_id=p_sender RETURNING * INTO state;
 ELSIF p_action='status' THEN
   UPDATE public.qz_agent_inbox_state SET status=p_value,status_received_at=p_seen,updated_at=now() WHERE page_id='1325251320681332' AND sender_id=p_sender RETURNING * INTO state;
 ELSE
   UPDATE public.qz_agent_inbox_state SET draft_text=p_value,draft_reviewed=(p_action='approve'),updated_at=now() WHERE page_id='1325251320681332' AND sender_id=p_sender RETURNING * INTO state;
 END IF;
 RETURN jsonb_build_object('status',state.status,'last_read_received_at',state.last_read_received_at,'draft_reviewed',state.draft_reviewed,'updated_at',state.updated_at);
END; $$;

REVOKE ALL ON FUNCTION public.qz_agent_inbox_list(text,text,integer,integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.qz_agent_inbox_thread(text,integer,integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.qz_agent_inbox_update(text,text,text,timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.qz_agent_inbox_list(text,text,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_inbox_thread(text,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.qz_agent_inbox_update(text,text,text,timestamptz) TO authenticated;