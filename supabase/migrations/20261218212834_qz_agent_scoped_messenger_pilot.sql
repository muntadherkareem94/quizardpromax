-- An operator must explicitly provision one test recipient. No session is created here.
create schema qz_agent_pilot;
revoke all on schema qz_agent_pilot from public, anon, authenticated;
grant usage on schema qz_agent_pilot to service_role;
create table qz_agent_pilot.session (
  page_id text primary key,
  sender_id text not null,
  anchor text not null,
  config_revision uuid not null,
  recipient_revision uuid not null,
  started_at timestamptz not null default clock_timestamp(),
  ends_at timestamptz not null,
  attempts int not null default 0 check(attempts between 0 and 10),
  ticket uuid default gen_random_uuid(),
  check(ends_at>started_at and ends_at<=started_at+interval '1 hour'),
  foreign key(page_id,anchor) references public.qz_agent_messenger_inbox(page_id,message_id) on delete cascade
);
alter table qz_agent_pilot.session enable row level security;
revoke all on qz_agent_pilot.session from public, anon, authenticated, service_role;
grant select, update(attempts,ticket) on qz_agent_pilot.session to service_role;

-- Only the signed receiver processes new IDs. A one-use ticket can start the
-- session with the stored, approved greeting. Never accept a destination or
-- message body from an HTTP caller.
create function public.qz_agent_pilot_gate(
  p_action text, p_mid text default null, p_id uuid default null, p_ticket uuid default null
) returns jsonb language plpgsql security invoker set search_path='' as $gate$
declare
  t qz_agent_pilot.session; l public.qz_agent_sales_leads;
  i public.qz_agent_messenger_inbox; d public.qz_agent_auto_decisions;
  o public.qz_agent_messenger_outbox;
  stop constant jsonb := jsonb_build_object('code','CLOSED');
begin
  if current_user not in ('postgres','service_role') then raise insufficient_privilege; end if;
  if p_action is null or p_action not in ('start','check','reserve','preflight') then return stop; end if;
  select * into t from qz_agent_pilot.session where page_id='1325251320681332' for update;
  if not found or clock_timestamp() not between t.started_at and t.ends_at
    or (p_action<>'preflight' and t.attempts>=10) then return stop; end if;
  if not exists(select 1 from public.qz_agent_auto_settings c
      where c.page_id=t.page_id and c.mode='shadow' and c.revision=t.config_revision)
    then return stop; end if;
  select * into l from public.qz_agent_sales_leads where page_id=t.page_id
    and sender_id=t.sender_id and is_test and revision=t.recipient_revision;
  if not found or not exists(select 1 from public.users u where u.id=l.updated_by and u.role='admin')
    then return stop; end if;
  if p_action='start' then
    if t.ticket is null or p_ticket is distinct from t.ticket or t.attempts<>0 then return stop; end if;
    update qz_agent_pilot.session set ticket=null where page_id=t.page_id;
    return jsonb_build_object('code','START','mid',t.anchor);
  end if;
  select * into i from public.qz_agent_messenger_inbox where page_id=t.page_id
    and sender_id=t.sender_id and message_id=p_mid;
  if not found or i.message_at>clock_timestamp() or i.message_at<=clock_timestamp()-interval '23 hours' then return stop; end if;
  if i.message_id=t.anchor then
    if i.message_text<>'مرحبا' or t.ticket is not null then return stop; end if;
  elsif i.received_at<t.started_at or i.message_at<t.started_at or i.message_at<clock_timestamp()-interval '10 minutes'
    or i.received_at>=t.ends_at then return stop; end if;
  select * into d from public.qz_agent_auto_decisions where page_id=t.page_id and sender_id=t.sender_id and message_id=p_mid for update;
  if not found or d.mode<>'shadow' or d.decision<>'review'
    or d.reason in ('context_out_of_order','test_conversation','human_or_test','stale_or_future') then return stop; end if;
  if exists(select 1 from public.qz_agent_messenger_outbox x where x.page_id=t.page_id and x.sender_id=t.sender_id
    and (x.status in ('unknown','pending') or (x.source='manual' and x.created_at>=i.received_at))
    and (p_action<>'preflight' or x.id is distinct from p_id)) then return stop; end if;
  if p_action='preflight' then
    select * into o from public.qz_agent_messenger_outbox where id=p_id and id=d.outbox_id
      and page_id=t.page_id and sender_id=t.sender_id and status='pending' and source='auto'
      and created_at>=t.started_at and created_at>clock_timestamp()-interval '60 seconds'
      and authorized_through=i.received_at and body=d.reply;
    if not found then return stop; end if;
    return jsonb_build_object('code','READY','sender',t.sender_id,'body',o.body);
  end if;
  if d.outbox_id is not null or exists(select 1 from public.qz_agent_messenger_outbox
     where page_id=t.page_id and sender_id=t.sender_id and authorized_through=i.received_at and status<>'rejected') then return stop; end if;
  if p_action='check' then return jsonb_build_object('code','OPEN','anchor',i.message_id=t.anchor); end if;
  if nullif(btrim(d.reply),'') is null or char_length(d.reply)>2000 or d.rule_key is null
    or (i.message_id=t.anchor and (d.rule_key<>'greeting' or d.reply is distinct from (public.qz_agent_auto_rule('مرحبا')->>'reply')))
    then return stop; end if;
  insert into public.qz_agent_messenger_outbox(page_id,sender_id,draft_revision,body,administrator_id,authorized_through,source)
    values(t.page_id,t.sender_id,gen_random_uuid(),d.reply,l.updated_by,i.received_at,'auto') returning * into o;
  update public.qz_agent_auto_decisions set outbox_id=o.id where page_id=t.page_id and message_id=p_mid;
  update qz_agent_pilot.session set attempts=attempts+1 where page_id=t.page_id;
  return jsonb_build_object('code','RESERVED','id',o.id);
end $gate$;
revoke all on function public.qz_agent_pilot_gate(text,text,uuid,uuid) from public, anon, authenticated;
grant execute on function public.qz_agent_pilot_gate(text,text,uuid,uuid) to service_role;
