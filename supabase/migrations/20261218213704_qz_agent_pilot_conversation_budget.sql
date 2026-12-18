-- A time-limited test conversation has its own explicit, non-renewing
-- allowance. It does not change the daily limit on unpublished drafts.
alter table qz_agent_pilot.session
  add column model_slots smallint not null default 0 check (model_slots between 0 and 10),
  add column model_mids text[] not null default array[]::text[],
  add constraint qz_pilot_slots check (cardinality(model_mids)<=model_slots);
grant update(model_mids) on qz_agent_pilot.session to service_role;

create function public.qz_agent_pilot_reserve_model(p_mid text)
returns integer language plpgsql security invoker set search_path='' as $f$
declare
  gate jsonb;
  used integer;
begin
  if current_user not in ('postgres','service_role') then raise insufficient_privilege; end if;
  -- Locks and checks the same single account, time, inbound, decision and send cap.
  gate:=public.qz_agent_pilot_gate('check',p_mid);
  if gate->>'code' is distinct from 'OPEN' or gate->>'anchor' is distinct from 'false'
    then return null; end if;
  update qz_agent_pilot.session t
    set model_mids=array_append(t.model_mids,p_mid)
    where t.page_id='1325251320681332' and t.ticket is null
      and t.ends_at>clock_timestamp() and t.attempts<10
      and cardinality(t.model_mids)<t.model_slots and not(p_mid=any(t.model_mids))
    returning cardinality(t.model_mids) into used;
  return used;
end $f$;
revoke all on function public.qz_agent_pilot_reserve_model(text) from public,anon,authenticated;
grant execute on function public.qz_agent_pilot_reserve_model(text) to service_role;
