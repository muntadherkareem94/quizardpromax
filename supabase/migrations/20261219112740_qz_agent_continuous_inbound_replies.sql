-- Confirmed, always-on live mode uses a nullable cap. Existing pilot settings
-- keep their caps and their separate consent, including on upgrade.
alter table public.qz_agent_auto_settings alter column daily_limit drop not null;
alter table public.qz_agent_auto_settings add constraint qz_continuous_live_only
  check (daily_limit is not null or mode='live');
CREATE OR REPLACE FUNCTION public.qz_agent_auto_configure(p_revision uuid, p_mode text, p_limit integer, p_confirm_live boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE cfg public.qz_agent_auto_settings;
BEGIN
 IF auth.uid() IS NULL OR NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Super Admin required' USING ERRCODE='42501'; END IF;
 IF p_mode IS NULL OR p_mode NOT IN ('off','shadow','live') OR (p_limit IS NULL AND p_mode<>'live') OR (p_limit IS NOT NULL AND p_limit NOT BETWEEN 1 AND 30) OR p_revision IS NULL OR (p_mode='live' AND p_confirm_live IS DISTINCT FROM true) THEN RAISE EXCEPTION 'Invalid settings or live confirmation required' USING ERRCODE='22023'; END IF;
 UPDATE public.qz_agent_auto_settings SET mode=p_mode,daily_limit=p_limit,live_since=CASE WHEN p_mode='live' THEN now() END,updated_by=auth.uid(),updated_at=now(),revision=gen_random_uuid()
 WHERE page_id='1325251320681332' AND revision=p_revision RETURNING * INTO cfg;
 IF NOT FOUND THEN RETURN jsonb_build_object('ok',false,'code','CONFLICT'); END IF;
 RETURN jsonb_build_object('ok',true,'settings',to_jsonb(cfg)-'updated_by'-'page_id');
END; $function$
;
CREATE OR REPLACE FUNCTION public.qz_agent_auto_claim(p_message_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE cfg public.qz_agent_auto_settings; d public.qz_agent_auto_decisions; i public.qz_agent_messenger_inbox; st public.qz_agent_inbox_state; o public.qz_agent_messenger_outbox; r jsonb; why text;
BEGIN
 -- Serialize pilot reservations and settings changes; permissions below service role only.
 SELECT * INTO cfg FROM public.qz_agent_auto_settings WHERE page_id='1325251320681332' FOR UPDATE;
 IF NOT FOUND OR cfg.mode<>'live' OR cfg.live_since IS NULL OR cfg.daily_limit IS NULL THEN RETURN jsonb_build_object('code','NOT_LIVE'); END IF;
 SELECT * INTO d FROM public.qz_agent_auto_decisions WHERE page_id=cfg.page_id AND message_id=p_message_id FOR UPDATE;
 IF NOT FOUND OR d.mode<>'live' OR d.decision<>'eligible' OR d.outbox_id IS NOT NULL OR d.evaluated_at<cfg.live_since THEN RETURN jsonb_build_object('code','NOT_ELIGIBLE'); END IF;
 SELECT * INTO i FROM public.qz_agent_messenger_inbox WHERE page_id=cfg.page_id AND message_id=p_message_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('code','NOT_ELIGIBLE'); END IF;
 r:=public.qz_agent_auto_rule(i.message_text);
 IF NOT coalesce((r->>'eligible')::boolean,false) OR r->>'reply' IS DISTINCT FROM d.reply OR r->>'rule' IS DISTINCT FROM d.rule_key THEN why:='rule_changed';
 ELSIF i.message_at<=now()-interval '10 minutes' OR i.message_at>now() OR i.received_at<=now()-interval '2 minutes' THEN why:='stale_or_future';
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_sales_leads WHERE page_id=i.page_id AND sender_id=i.sender_id) THEN why:='human_or_test';
 ELSIF (SELECT count(*) FROM public.qz_agent_messenger_inbox WHERE page_id=i.page_id AND sender_id=i.sender_id)<>1 THEN why:='existing_conversation';
 ELSIF cfg.updated_by IS NULL OR NOT EXISTS(SELECT 1 FROM public.users WHERE id=cfg.updated_by AND role='admin') THEN why:='admin_missing';
 ELSIF (SELECT count(*) FROM public.qz_agent_messenger_outbox WHERE page_id=i.page_id AND source='auto' AND created_at>=date_trunc('day',now(),'UTC'))>=cfg.daily_limit THEN why:='daily_limit';
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox WHERE page_id=i.page_id AND source='auto' AND status IN ('pending','unknown')) THEN why:='uncertain_delivery';
 END IF;
 IF why IS NULL THEN
   INSERT INTO public.qz_agent_inbox_state(page_id,sender_id) VALUES(i.page_id,i.sender_id) ON CONFLICT DO NOTHING;
   SELECT * INTO st FROM public.qz_agent_inbox_state WHERE page_id=i.page_id AND sender_id=i.sender_id FOR UPDATE;
   IF st.draft_text<>'' OR st.draft_reviewed OR st.last_read_received_at IS NOT NULL OR st.status_received_at IS NOT NULL OR st.status<>'open' THEN why:='human_or_test';
   ELSIF EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox WHERE page_id=i.page_id AND sender_id=i.sender_id) THEN why:='human_or_test';
   ELSIF (SELECT count(*) FROM public.qz_agent_messenger_inbox WHERE page_id=i.page_id AND sender_id=i.sender_id)<>1 THEN why:='existing_conversation';
   END IF;
 END IF;
 IF why IS NOT NULL THEN
   UPDATE public.qz_agent_auto_decisions SET decision='blocked',reason=why WHERE page_id=d.page_id AND message_id=d.message_id;
   RETURN jsonb_build_object('code','BLOCKED','reason',why);
 END IF;
 INSERT INTO public.qz_agent_messenger_outbox(page_id,sender_id,draft_revision,body,administrator_id,authorized_through,source)
 VALUES(i.page_id,i.sender_id,gen_random_uuid(),d.reply,cfg.updated_by,i.received_at,'auto') RETURNING * INTO o;
 UPDATE public.qz_agent_auto_decisions SET decision='claimed',reason='reserved',outbox_id=o.id WHERE page_id=d.page_id AND message_id=d.message_id;
 RETURN jsonb_build_object('code','CLAIMED','id',o.id,'sender',i.sender_id,'body',o.body);
END; $function$
;
CREATE OR REPLACE FUNCTION public.qz_agent_auto_on_inbound()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE cfg public.qz_agent_auto_settings; r jsonb; choice text; why text; history text[]; previous_at timestamptz;
BEGIN
 IF NEW.page_id<>'1325251320681332' THEN RETURN NEW; END IF;
 SELECT * INTO cfg FROM public.qz_agent_auto_settings WHERE page_id=NEW.page_id;
 IF NOT FOUND OR cfg.mode='off' OR NEW.sender_id !~ '^[0-9]{1,40}$' THEN RETURN NEW; END IF;
 IF cfg.mode='live' AND cfg.daily_limit IS NULL THEN
   IF NEW.sender_id=NEW.page_id OR NEW.message_at<cfg.live_since OR NEW.received_at<cfg.live_since
      OR NEW.message_at<clock_timestamp()-interval '10 minutes' OR NEW.message_at>clock_timestamp()+interval '5 seconds'
   THEN choice:='blocked'; why:='stale_or_future';
   ELSE choice:='review'; why:='live_inbound'; END IF;
 ELSIF NEW.message_text ILIKE '%Quizard AI Agent final webhook test%' THEN choice:='blocked';why:='test_conversation';
 ELSIF NEW.message_at<now()-interval '10 minutes' OR NEW.message_at>now() THEN choice:='blocked';why:='stale_or_future';
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_sales_leads WHERE page_id=NEW.page_id AND sender_id=NEW.sender_id AND is_test) THEN
   -- Explicit test accounts may exercise the review-only simulator, never automatic delivery.
   choice:='blocked';why:='test_conversation';
   IF cfg.mode='shadow' THEN
     choice:='review';why:='context_unresolved';
     IF EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox n WHERE n.page_id=NEW.page_id AND n.sender_id=NEW.sender_id AND n.message_id<>NEW.message_id AND n.message_at>=NEW.message_at) THEN
       why:='context_out_of_order';
     ELSE
       SELECT array_agg(h.message_text ORDER BY h.message_at,h.received_at,h.message_id) INTO history
       FROM (SELECT n.message_text,n.message_at,n.received_at,n.message_id FROM public.qz_agent_messenger_inbox n
         WHERE n.page_id=NEW.page_id AND n.sender_id=NEW.sender_id AND n.message_at<NEW.message_at
         AND n.message_at>=NEW.message_at-interval '30 minutes'
         AND NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox o WHERE o.page_id=n.page_id AND o.sender_id=n.sender_id AND o.created_at>=n.message_at AND o.created_at<=NEW.message_at)
         ORDER BY n.message_at DESC,n.received_at DESC,n.message_id DESC LIMIT 4) h;
       r:=public.qz_agent_auto_context_rule(coalesce(history,ARRAY[]::text[]),NEW.message_text);
       IF coalesce((r->>'eligible')::boolean,false) THEN
         why:=CASE WHEN coalesce((r->>'context_used')::boolean,false) THEN 'context_shadow_only' ELSE 'existing_shadow_rule' END;
       ELSE
         why:=coalesce(r->>'reason','context_unresolved');
         r:=public.qz_agent_sales_advice(coalesce(history,ARRAY[]::text[]),NEW.message_text);
         IF coalesce((r->>'advice')::boolean,false) THEN why:='sales_shadow_only'; END IF;
       END IF;
     END IF;
   END IF;
 ELSIF EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox WHERE page_id=NEW.page_id AND sender_id=NEW.sender_id AND message_id<>NEW.message_id) THEN
   choice:='review';why:='existing_conversation';
   -- Existing conversations NEVER qualify for automatic sending. Only shadow records a proposal.
   IF cfg.mode='shadow' THEN
     IF EXISTS(SELECT 1 FROM public.qz_agent_messenger_inbox n WHERE n.page_id=NEW.page_id AND n.sender_id=NEW.sender_id AND n.message_id<>NEW.message_id AND n.message_at>=NEW.message_at) THEN
       why:='context_out_of_order';
     ELSIF EXISTS(SELECT 1 FROM public.qz_agent_inbox_state s WHERE s.page_id=NEW.page_id AND s.sender_id=NEW.sender_id AND (s.status<>'open' OR s.draft_reviewed OR s.draft_text<>'')) THEN
       why:='human_or_test';
     ELSE
       SELECT array_agg(h.message_text ORDER BY h.message_at,h.received_at,h.message_id),max(h.message_at)
       INTO history,previous_at
       FROM (SELECT n.message_text,n.message_at,n.received_at,n.message_id FROM public.qz_agent_messenger_inbox n
         WHERE n.page_id=NEW.page_id AND n.sender_id=NEW.sender_id AND n.message_at<NEW.message_at
         AND n.message_at>=NEW.message_at-interval '30 minutes'
         ORDER BY n.message_at DESC,n.received_at DESC,n.message_id DESC LIMIT 4) h;
       -- Never infer across human responses or delivery whose state is unknown.
       IF history IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.qz_agent_messenger_outbox o WHERE o.page_id=NEW.page_id AND o.sender_id=NEW.sender_id AND o.created_at>=NEW.message_at-interval '30 minutes' AND o.source='manual') THEN
         r:=public.qz_agent_auto_context_rule(history,NEW.message_text);
         IF coalesce((r->>'eligible')::boolean,false) THEN
           why:=CASE WHEN coalesce((r->>'context_used')::boolean,false) THEN 'context_shadow_only' ELSE 'existing_shadow_rule' END;
         ELSE
           why:=coalesce(r->>'reason','context_unresolved');
           r:=public.qz_agent_sales_advice(history,NEW.message_text);
           IF coalesce((r->>'advice')::boolean,false) THEN why:='sales_shadow_only'; END IF;
         END IF;
       ELSE why:='context_expired_or_human'; END IF;
     END IF;
   END IF;
 ELSE
   r:=public.qz_agent_auto_rule(NEW.message_text);
   IF coalesce((r->>'eligible')::boolean,false) THEN choice:='eligible';why:=coalesce(r->>'reason','exact_safe_rule');
   ELSE choice:='review';why:=coalesce(r->>'reason','outside_allowlist');
     IF cfg.mode='shadow' THEN
       r:=public.qz_agent_sales_advice(ARRAY[]::text[],NEW.message_text);
       IF coalesce((r->>'advice')::boolean,false) THEN why:='sales_shadow_only'; END IF;
     END IF;
   END IF;
 END IF;
 INSERT INTO public.qz_agent_auto_decisions(page_id,message_id,sender_id,mode,decision,reason,rule_key,reply)
 VALUES(NEW.page_id,NEW.message_id,NEW.sender_id,cfg.mode,choice,why,
  CASE WHEN choice='eligible' OR why IN ('context_shadow_only','existing_shadow_rule','sales_shadow_only') THEN r->>'rule' END,
  CASE WHEN choice='eligible' OR why IN ('context_shadow_only','existing_shadow_rule','sales_shadow_only') THEN r->>'reply' END)
 ON CONFLICT DO NOTHING;
 RETURN NEW;
EXCEPTION WHEN OTHERS THEN
 RAISE WARNING 'Quizard auto decision failed: %',SQLSTATE;
 RETURN NEW;
END; $function$
;

-- Read current, published data in a single request. No customer data or credentials.
create function public.qz_agent_live_catalog() returns jsonb
language plpgsql stable security invoker set search_path='' as $catalog$
begin
 if current_user not in ('postgres','service_role') then raise insufficient_privilege; end if;
 return jsonb_build_object(
   'catalogs',(select coalesce(jsonb_agg(public.qz_agent_conversation_catalog(s.speciality) order by s.speciality),'[]')
       from public.qz_subscription_specialties s where s.enabled),
   'knowledge',(select coalesce(jsonb_agg(k),'[]') from (
       select question,answer from public.qz_agent_knowledge
       where enabled and approved_by is not null and scope='*' order by question limit 40) k));
end $catalog$;
revoke all on function public.qz_agent_live_catalog() from public,anon,authenticated;
grant execute on function public.qz_agent_live_catalog() to service_role;
grant update(reserved_at) on qz_agent_pilot.model_calls to service_role;

-- The only destination is the sender of a fresh signed/Graph-verified inbound.
-- A retry can recover a lost preparation lease, never an attempted send.
create function public.qz_agent_live_gate(p_action text,p_mid text,p_id uuid default null,
 p_reply text default null,p_rule text default null) returns jsonb
language plpgsql security invoker set search_path='' as $gate$
declare
 c public.qz_agent_auto_settings; d public.qz_agent_auto_decisions;
 i public.qz_agent_messenger_inbox; o public.qz_agent_messenger_outbox;
 stop constant jsonb:=jsonb_build_object('code','CLOSED');
 history jsonb; direct jsonb;
begin
 if current_user not in ('postgres','service_role') then raise insufficient_privilege; end if;
 if p_action is null or p_action not in ('prepare','reserve','preflight') then return stop; end if;
 select * into c from public.qz_agent_auto_settings where page_id='1325251320681332' for share;
 if not found or c.mode<>'live' or c.daily_limit is not null or c.live_since is null
    or not exists(select from public.users u where u.id=c.updated_by and u.role='admin') then return stop; end if;
 select * into d from public.qz_agent_auto_decisions where page_id=c.page_id and message_id=p_mid for update;
 if not found or d.mode<>'live' or d.evaluated_at<c.live_since
    or (p_action='preflight' and (d.decision<>'claimed' or d.outbox_id is distinct from p_id or p_id is null))
    or (p_action<>'preflight' and (d.decision<>'review' or d.reason<>'live_inbound' or d.outbox_id is not null)) then return stop; end if;
 select * into i from public.qz_agent_messenger_inbox where page_id=c.page_id and message_id=p_mid and sender_id=d.sender_id;
 if not found or i.sender_id=c.page_id or i.message_at<c.live_since or i.received_at<c.live_since
    or i.message_at<=clock_timestamp()-interval '10 minutes' or i.message_at>clock_timestamp()+interval '5 seconds'
    or i.sender_id !~ '^[0-9]{1,40}$' then return stop; end if;
 if exists(select from public.qz_agent_messenger_inbox n where n.page_id=c.page_id and n.sender_id=i.sender_id
   and (n.message_at,n.received_at,n.message_id)>(i.message_at,i.received_at,i.message_id)) then return stop; end if;
 if exists(select from public.qz_agent_inbox_state s where s.page_id=c.page_id and s.sender_id=i.sender_id
   and ((s.status<>'open' and s.status_received_at>=i.received_at) or (s.draft_text<>'' and s.updated_at>=i.received_at))) then return stop; end if;
 if exists(select from public.qz_agent_messenger_outbox x where x.page_id=c.page_id and x.sender_id=i.sender_id
   and (p_action<>'preflight' or x.id is distinct from p_id)
   and (x.status='pending' or (x.status='unknown' and x.created_at>=i.message_at-interval '60 seconds')
      or (x.status='sent' and (x.created_at>=i.message_at or x.authorized_through>=i.received_at)))) then return stop; end if;
 if p_action='preflight' then
   select * into o from public.qz_agent_messenger_outbox where id=p_id and id=d.outbox_id
    and page_id=c.page_id and sender_id=i.sender_id and status='pending' and source='auto' and body=d.reply
    and created_at>=c.live_since and created_at>clock_timestamp()-interval '60 seconds' and authorized_through=i.received_at;
   if not found then return stop; end if;
   return jsonb_build_object('code','READY','sender',i.sender_id,'body',o.body);
 end if;
 if p_action='prepare' then
   insert into qz_agent_pilot.model_calls as mc(page_id,message_id) values(c.page_id,p_mid)
   on conflict(page_id,message_id) do update set reserved_at=clock_timestamp()
     where mc.reserved_at<clock_timestamp()-interval '60 seconds';
   if not found then return stop; end if;
   select coalesce(jsonb_agg(jsonb_build_object('role',t.actor,'text',t.body) order by t.ts,t.received),'[]')
   into history from (
     select * from (
       select 'user' actor,n.message_text body,n.message_at ts,n.received_at received from public.qz_agent_messenger_inbox n
        where n.page_id=c.page_id and n.sender_id=i.sender_id and n.message_id<>p_mid
          and n.message_at between i.message_at-interval '7 days' and i.message_at
       union all
       select 'assistant',x.body,x.finished_at,x.created_at from public.qz_agent_messenger_outbox x
        where x.page_id=c.page_id and x.sender_id=i.sender_id and x.status='sent'
          and x.finished_at between i.message_at-interval '7 days' and i.message_at
     ) h order by ts desc,received desc limit 12
   ) t;
   begin
     direct:=public.qz_agent_auto_rule(i.message_text);
   exception when others then direct:=null; end;
   return jsonb_build_object('code','READY','latest',i.message_text,'history',history,'direct',direct);
 end if;
 if nullif(btrim(p_reply),'') is null or char_length(p_reply)>2000 or p_rule is null
   or p_rule !~ '^live_[a-z_]{1,55}$' or not exists(select from qz_agent_pilot.model_calls mc
     where mc.page_id=c.page_id and mc.message_id=p_mid and mc.reserved_at>=clock_timestamp()-interval '60 seconds')
   then return stop; end if;
 insert into public.qz_agent_messenger_outbox(page_id,sender_id,draft_revision,body,administrator_id,authorized_through,source)
 values(c.page_id,i.sender_id,gen_random_uuid(),p_reply,c.updated_by,i.received_at,'auto') returning * into o;
 update public.qz_agent_auto_decisions set decision='claimed',reason='reserved',outbox_id=o.id,reply=o.body,rule_key=p_rule
 where page_id=c.page_id and message_id=p_mid;
 return jsonb_build_object('code','RESERVED','id',o.id);
end $gate$;
revoke all on function public.qz_agent_live_gate(text,text,uuid,text,text) from public,anon,authenticated;
grant execute on function public.qz_agent_live_gate(text,text,uuid,text,text) to service_role;

-- Recovery is now scoped by the current page activation rather than a test session.
alter table qz_agent_pilot.sync_state drop constraint sync_state_page_id_fkey,
 add constraint sync_state_page_id_fkey foreign key(page_id) references public.qz_agent_auto_settings(page_id) on delete cascade;
create or replace function qz_agent_pilot.enqueue_sync() returns integer
language plpgsql security invoker set search_path='' as $sync$
declare
  job record;
  http_status integer;
begin
  -- No locks during the request. The service rotates the ticket before
  -- acknowledging the call. A retry of the same ticket is not accepted.
  select s.endpoint,s.ticket into job from qz_agent_pilot.sync_state s
  join public.qz_agent_auto_settings c using(page_id)
  where s.enabled and c.mode='live' and c.daily_limit is null and c.live_since<=clock_timestamp()
    and exists (select from public.users u where u.id=c.updated_by and u.role='admin')
    and (s.started_at is null or s.started_at < clock_timestamp()-case when s.failed>=3 then interval '4 minutes 45 seconds' else interval '45 seconds' end);
  if not found then return null; end if;
  perform set_config('http.curlopt_timeout_ms','8000',true);
  select h.status into http_status from qz_agent_transport.http_post(
    job.endpoint, jsonb_build_object('ticket',job.ticket)::text,'application/json') as h;
  if http_status is distinct from 202 then
    raise exception 'Reconciliation was not acknowledged, status %',http_status;
  end if;
  return http_status;
end $sync$;
revoke all on function qz_agent_pilot.enqueue_sync() from public,anon,authenticated,service_role;

create or replace function public.qz_agent_accept_sync(p_ticket uuid) returns jsonb
language plpgsql security invoker set search_path='' as $lease$
declare
  job record;
begin
  if current_user not in ('postgres','service_role') then raise insufficient_privilege; end if;
  update qz_agent_pilot.sync_state s set ticket=gen_random_uuid(),run_id=gen_random_uuid(),started_at=clock_timestamp()
  from public.qz_agent_auto_settings c
  where s.page_id=c.page_id and s.enabled and c.mode='live' and c.daily_limit is null and c.live_since<=clock_timestamp()
    and exists (select from public.users u where u.id=c.updated_by and u.role='admin')
    and s.ticket=p_ticket and (s.started_at is null or s.started_at<clock_timestamp()-interval '45 seconds')
  returning s.run_id,c.page_id,c.live_since into job;
  if not found then return null; end if;
  return jsonb_build_object('run',job.run_id,'page',job.page_id,'since',job.live_since);
end $lease$;
revoke all on function public.qz_agent_accept_sync(uuid) from public,anon,authenticated;
grant execute on function public.qz_agent_accept_sync(uuid) to service_role;

