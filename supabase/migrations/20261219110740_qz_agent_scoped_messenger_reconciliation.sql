-- Optional recovery for the single opted-in conversation. The normal signed
-- webhook remains the primary path. Installing this migration enables no job.
create schema qz_agent_transport;
revoke all on schema qz_agent_transport from public,anon,authenticated,service_role;
create extension http with schema qz_agent_transport;

create table qz_agent_pilot.sync_state (
  page_id text primary key references qz_agent_pilot.session(page_id) on delete cascade,
  endpoint text not null check (endpoint ~ '^https://[a-z0-9]+[.]supabase[.]co/functions/v1/qz-agent-messenger-webhook/reconcile$'),
  enabled boolean not null default false,
  ticket uuid not null default gen_random_uuid(), run_id uuid, started_at timestamptz,
  checked_at timestamptz, success_at timestamptz, last_result text, failed int not null default 0
);
alter table qz_agent_pilot.sync_state enable row level security;
revoke all on qz_agent_pilot.sync_state from public,anon,authenticated,service_role;
grant select,update(ticket,run_id,started_at,checked_at,success_at,last_result,failed)
  on qz_agent_pilot.sync_state to service_role;

-- The scheduled statement never contains a secret, sender id or reply.
create function qz_agent_pilot.enqueue_sync() returns integer
language plpgsql security invoker set search_path='' as $sync$
declare
  job record;
  http_status integer;
begin
  -- No locks during the request. The service rotates the ticket before
  -- acknowledging the call. A retry of the same ticket is not accepted.
  select s.endpoint,s.ticket into job from qz_agent_pilot.sync_state s
  join qz_agent_pilot.session t using(page_id)
  join public.qz_agent_sales_leads l on (l.page_id,l.sender_id,l.revision)=(t.page_id,t.sender_id,t.recipient_revision)
  join public.qz_agent_auto_settings c on (c.page_id,c.revision)=(t.page_id,t.config_revision)
  where s.enabled and t.continuous and c.mode='shadow'
    and t.ticket is null and t.started_at<=clock_timestamp() and l.is_test
    and exists (select from public.users u where u.id=l.updated_by and u.role='admin')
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

create function public.qz_agent_accept_sync(p_ticket uuid) returns jsonb
language plpgsql security invoker set search_path='' as $lease$
declare
  job record;
begin
  if current_user not in ('postgres','service_role') then raise insufficient_privilege; end if;
  update qz_agent_pilot.sync_state s set ticket=gen_random_uuid(),run_id=gen_random_uuid(),started_at=clock_timestamp()
  from qz_agent_pilot.session t
  join public.qz_agent_sales_leads l on (l.page_id,l.sender_id,l.revision)=(t.page_id,t.sender_id,t.recipient_revision)
  join public.qz_agent_auto_settings c on (c.page_id,c.revision)=(t.page_id,t.config_revision)
  where s.page_id=t.page_id and s.enabled and t.continuous and c.mode='shadow'
    and t.started_at<=clock_timestamp() and t.ticket is null and l.is_test
    and exists(select from public.users u where u.id=l.updated_by and u.role='admin')
    and s.ticket=p_ticket and (s.started_at is null or s.started_at<clock_timestamp()-interval '45 seconds')
  returning s.run_id,t.sender_id,t.page_id,t.started_at into job;
  if not found then return null; end if;
  return jsonb_build_object('run',job.run_id,'sender',job.sender_id,'page',job.page_id,'since',job.started_at,
    'last_send',(select max(o.finished_at) from public.qz_agent_messenger_outbox o where
      (o.sender_id,o.page_id)=(job.sender_id,job.page_id) and o.status='sent'));
end $lease$;
revoke all on function public.qz_agent_accept_sync(uuid) from public,anon,authenticated;
grant execute on function public.qz_agent_accept_sync(uuid) to service_role;

create function public.qz_agent_end_sync(p_run uuid,p_result text) returns boolean
language plpgsql security invoker set search_path='' as $finish$
declare ok boolean;
begin
  if current_user not in ('postgres','service_role') then raise insufficient_privilege; end if;
  if p_result is null or p_result!~'^[A-Z_]{1,48}$' then return false; end if;
  ok:=p_result in ('IDLE','FRESH','ANSWERED','INELIGIBLE','SENT','NO_RESERVATION','CLOSED','STALE');
  update qz_agent_pilot.sync_state set checked_at=clock_timestamp(),last_result=p_result,
    success_at=case when ok then clock_timestamp() else success_at end,
    failed=case when ok then 0 else failed+1 end
  where run_id=p_run and started_at is not null and (checked_at is null or checked_at<started_at);
  return found;
end $finish$;
revoke all on function public.qz_agent_end_sync(uuid,text) from public,anon,authenticated;
grant execute on function public.qz_agent_end_sync(uuid,text) to service_role;
