-- ProofPort Paystack webhook lease-based recovery and operator replay.
-- Adds only ProofPort-owned columns/functions. No provider calls or customer data changes.
begin;

alter table public.proofport_webhook_events
  add column if not exists processing_started_at timestamptz,
  add column if not exists processing_lease_until timestamptz,
  add column if not exists manual_replay_count integer not null default 0;

alter table public.proofport_webhook_events
  drop constraint if exists proofport_webhook_events_status_check;
alter table public.proofport_webhook_events
  add constraint proofport_webhook_events_status_check
  check (status in ('received','processing','retry','processed','ignored','failed'));

alter table public.proofport_webhook_events
  drop constraint if exists proofport_webhook_events_manual_replay_count_check;
alter table public.proofport_webhook_events
  add constraint proofport_webhook_events_manual_replay_count_check
  check (manual_replay_count between 0 and 3);

create index if not exists proofport_webhook_events_recovery_claim_idx
  on public.proofport_webhook_events(status, retry_after, processing_lease_until, received_at)
  where provider='paystack' and status in ('received','retry','processing');

create or replace function proofport_private.clear_paystack_webhook_lease()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status <> 'processing' then
    new.processing_started_at := null;
    new.processing_lease_until := null;
  end if;
  return new;
end;
$$;

drop trigger if exists proofport_webhook_clear_lease on public.proofport_webhook_events;
create trigger proofport_webhook_clear_lease
before insert or update of status on public.proofport_webhook_events
for each row execute function proofport_private.clear_paystack_webhook_lease();

create or replace function public.proofport_record_paystack_webhook_event(
  p_payload_sha256 text,
  p_event_name text,
  p_reference text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  event_row public.proofport_webhook_events%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role is required';
  end if;
  if p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$'
     or p_event_name is null or length(p_event_name) < 1 or length(p_event_name) > 100
     or (p_reference is not null and length(p_reference) > 100) then
    raise exception 'Invalid Paystack webhook receipt';
  end if;

  insert into public.proofport_webhook_events(
    provider,payload_sha256,event_name,reference,status,attempt_count,max_attempts,
    processing_detail,processed_at,last_received_at
  )
  values (
    'paystack',p_payload_sha256,p_event_name,p_reference,
    case when p_event_name='charge.success' then 'received' else 'ignored' end,
    1,8,
    case when p_event_name='charge.success' then null else 'Unsupported signed Paystack event; no billing side effect was applied' end,
    case when p_event_name='charge.success' then null else now() end,
    now()
  )
  on conflict (payload_sha256) do update
  set attempt_count = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed','processing')
          then public.proofport_webhook_events.attempt_count
        else least(public.proofport_webhook_events.attempt_count + 1,
                   public.proofport_webhook_events.max_attempts)
      end,
      status = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed','processing')
          then public.proofport_webhook_events.status
        else 'received'
      end,
      processing_detail = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed','processing')
          then public.proofport_webhook_events.processing_detail
        else null
      end,
      processed_at = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed','processing')
          then public.proofport_webhook_events.processed_at
        else null
      end,
      last_error = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed','processing')
          then public.proofport_webhook_events.last_error
        else null
      end,
      retry_after = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed','processing')
          then public.proofport_webhook_events.retry_after
        else null
      end,
      last_received_at=now()
  returning * into event_row;

  return jsonb_build_object(
    'id',event_row.id,
    'status',event_row.status,
    'attempt_count',event_row.attempt_count,
    'max_attempts',event_row.max_attempts,
    'terminal',event_row.status in ('processed','ignored','failed')
  );
end;
$$;

create or replace function public.proofport_claim_paystack_webhook_events(
  p_payload_sha256 text default null,
  p_limit integer default 25,
  p_lease_seconds integer default 180,
  p_count_attempt boolean default true
)
returns table(
  payload_sha256 text,
  reference text,
  event_name text,
  attempt_count integer,
  max_attempts integer
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role is required';
  end if;
  if p_payload_sha256 is not null and p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid Paystack webhook hash';
  end if;

  return query
  with due_events as (
    select e.id
    from public.proofport_webhook_events e
    where e.provider='paystack'
      and (p_payload_sha256 is null or e.payload_sha256=p_payload_sha256)
      and (
        (e.status in ('received','retry') and coalesce(e.retry_after,e.received_at) <= now())
        or (e.status='processing' and
          (e.processing_lease_until is null or e.processing_lease_until <= now()))
      )
    order by coalesce(e.retry_after,e.received_at),e.received_at
    for update skip locked
    limit greatest(1,least(coalesce(p_limit,25),100))
  ),
  claimed as (
    update public.proofport_webhook_events e
    set status='processing',
        attempt_count=case when p_count_attempt
          then least(e.attempt_count+1,e.max_attempts)
          else e.attempt_count end,
        processing_started_at=now(),
        processing_lease_until=now()+make_interval(secs=>greatest(30,least(coalesce(p_lease_seconds,180),900))),
        last_error=null,
        retry_after=null
    from due_events d
    where e.id=d.id
    returning e.payload_sha256,e.reference,e.event_name,e.attempt_count,e.max_attempts
  )
  select c.payload_sha256,c.reference,c.event_name,c.attempt_count,c.max_attempts
  from claimed c;
end;
$$;

create or replace function public.proofport_replay_failed_paystack_webhook(
  p_payload_sha256 text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  event_row public.proofport_webhook_events%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role is required';
  end if;
  if p_payload_sha256 is null or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid Paystack webhook hash';
  end if;

  update public.proofport_webhook_events
  set status='retry',
      attempt_count=0,
      retry_after=now(),
      processed_at=null,
      last_error=null,
      processing_detail='Service-role operator requested a bounded replay',
      manual_replay_count=manual_replay_count+1
  where payload_sha256=p_payload_sha256
    and provider='paystack'
    and event_name='charge.success'
    and status='failed'
    and manual_replay_count < 3
  returning * into event_row;

  if not found then
    raise exception 'Only failed charge.success events with replay allowance can be replayed';
  end if;

  return jsonb_build_object(
    'status',event_row.status,
    'attempt_count',event_row.attempt_count,
    'manual_replay_count',event_row.manual_replay_count,
    'retry_after',event_row.retry_after
  );
end;
$$;

revoke all on function proofport_private.clear_paystack_webhook_lease() from public,anon,authenticated;
revoke all on function public.proofport_record_paystack_webhook_event(text,text,text) from public,anon,authenticated;
grant execute on function public.proofport_record_paystack_webhook_event(text,text,text) to service_role;
revoke all on function public.proofport_claim_paystack_webhook_events(text,integer,integer,boolean) from public,anon,authenticated;
grant execute on function public.proofport_claim_paystack_webhook_events(text,integer,integer,boolean) to service_role;
revoke all on function public.proofport_replay_failed_paystack_webhook(text) from public,anon,authenticated;
grant execute on function public.proofport_replay_failed_paystack_webhook(text) to service_role;

comment on function public.proofport_claim_paystack_webhook_events(text,integer,integer,boolean) is
  'Atomically claims due ProofPort Paystack receipts with SKIP LOCKED and a bounded lease. Service role only.';
comment on function public.proofport_replay_failed_paystack_webhook(text) is
  'Allows at most three explicit service-role replays of a dead-lettered Paystack charge.success receipt.';
comment on column public.proofport_webhook_events.processing_lease_until is
  'Expired leases make abandoned processing attempts eligible for safe recovery by another worker.';
commit;
