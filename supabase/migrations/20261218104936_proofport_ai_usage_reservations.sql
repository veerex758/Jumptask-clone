-- ProofPort AI usage reservations and settlement.
-- Existing rows represent requests already consumed by the previous metering
-- implementation, so they become completed usage without rewriting timestamps.
begin;

alter table public.proofport_ai_usage
  add column if not exists reservation_status text not null default 'completed'
    check (reservation_status in ('reserved','completed','released')),
  add column if not exists reservation_expires_at timestamptz,
  add column if not exists settled_at timestamptz,
  add column if not exists provider text,
  add column if not exists model text,
  add column if not exists failure_code text;

create index if not exists proofport_ai_usage_active_reservations_idx
  on public.proofport_ai_usage(workspace_id,user_id,reservation_expires_at)
  where reservation_status='reserved';

create or replace function public.proofport_reserve_ai_request(
  p_workspace_id uuid,
  p_user_id uuid,
  p_hourly_limit integer default 20,
  p_reservation_seconds integer default 120
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  used_count integer;
  reservation_id uuid;
  now_at timestamptz := pg_catalog.now();
begin
  if coalesce(auth.jwt() ->> 'role','') <> 'service_role' then
    raise exception 'Service role is required';
  end if;
  if p_workspace_id is null or p_user_id is null
     or p_hourly_limit < 1 or p_hourly_limit > 100
     or p_reservation_seconds < 30 or p_reservation_seconds > 300 then
    raise exception 'Invalid AI usage reservation';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_workspace_id::text || ':' || p_user_id::text, 0)
  );

  update public.proofport_ai_usage
  set reservation_status='released',
      settled_at=now_at,
      failure_code='reservation_expired'
  where workspace_id=p_workspace_id
    and user_id=p_user_id
    and reservation_status='reserved'
    and reservation_expires_at <= now_at;

  select count(*)::integer into used_count
  from public.proofport_ai_usage
  where workspace_id=p_workspace_id
    and user_id=p_user_id
    and requested_at >= now_at - interval '1 hour'
    and (
      reservation_status='completed'
      or (reservation_status='reserved' and reservation_expires_at > now_at)
    );

  if used_count >= p_hourly_limit then
    return null;
  end if;

  insert into public.proofport_ai_usage(
    workspace_id,user_id,requested_at,reservation_status,reservation_expires_at
  ) values (
    p_workspace_id,p_user_id,now_at,'reserved',
    now_at + make_interval(secs => p_reservation_seconds)
  )
  returning id into reservation_id;
  return reservation_id;
end;
$$;

create or replace function public.proofport_settle_ai_request(
  p_reservation_id uuid,
  p_completed boolean,
  p_provider text default null,
  p_model text default null,
  p_failure_code text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_status text;
  next_status text := case when coalesce(p_completed,false) then 'completed' else 'released' end;
  updated_count integer;
begin
  if coalesce(auth.jwt() ->> 'role','') <> 'service_role' then
    raise exception 'Service role is required';
  end if;
  if p_reservation_id is null then raise exception 'Reservation is required'; end if;

  update public.proofport_ai_usage
  set reservation_status=next_status,
      settled_at=pg_catalog.now(),
      provider=case when p_provider is null then null else left(p_provider,40) end,
      model=case when p_model is null then null else left(p_model,120) end,
      failure_code=case when p_failure_code is null then null else left(p_failure_code,80) end,
      reservation_expires_at=null
  where id=p_reservation_id and reservation_status='reserved';
  get diagnostics updated_count = row_count;
  if updated_count = 1 then return true; end if;

  select reservation_status into current_status
  from public.proofport_ai_usage where id=p_reservation_id;
  return current_status = next_status;
end;
$$;

revoke all on function public.proofport_reserve_ai_request(uuid,uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.proofport_reserve_ai_request(uuid,uuid,integer,integer) to service_role;
revoke all on function public.proofport_settle_ai_request(uuid,boolean,text,text,text) from public,anon,authenticated;
grant execute on function public.proofport_settle_ai_request(uuid,boolean,text,text,text) to service_role;

comment on table public.proofport_ai_usage is
  'AI request reservations and completed usage. Failed pre-delivery requests are released. Contains no prompts, answers or document contents.';
comment on column public.proofport_ai_usage.reservation_status is
  'reserved counts during the rolling window; completed consumes quota; released does not consume quota.';

commit;
