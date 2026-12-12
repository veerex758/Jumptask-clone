-- ProofPort Paystack webhook durable receipt and bounded retry ledger.
-- This is additive to the existing payment schema; it does not activate plans or
-- call Paystack. The deployed webhook must be updated separately before use.
begin;

alter table public.proofport_webhook_events
  add column if not exists max_attempts integer not null default 8,
  add column if not exists last_error text,
  add column if not exists retry_after timestamptz,
  add column if not exists last_received_at timestamptz not null default now();

alter table public.proofport_webhook_events
  drop constraint if exists proofport_webhook_events_status_check;
alter table public.proofport_webhook_events
  add constraint proofport_webhook_events_status_check
  check (status in ('received','retry','processed','ignored','failed'));

alter table public.proofport_webhook_events
  drop constraint if exists proofport_webhook_events_max_attempts_check;
alter table public.proofport_webhook_events
  add constraint proofport_webhook_events_max_attempts_check
  check (max_attempts between 1 and 20);

create index if not exists proofport_webhook_events_retry_idx
  on public.proofport_webhook_events(retry_after, received_at)
  where status in ('received','retry');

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
        when public.proofport_webhook_events.status in ('processed','ignored','failed')
          then public.proofport_webhook_events.attempt_count
        else least(public.proofport_webhook_events.attempt_count + 1,
                   public.proofport_webhook_events.max_attempts)
      end,
      status = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed')
          then public.proofport_webhook_events.status
        else 'received'
      end,
      processing_detail = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed')
          then public.proofport_webhook_events.processing_detail
        else null
      end,
      processed_at = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed')
          then public.proofport_webhook_events.processed_at
        else null
      end,
      last_error = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed')
          then public.proofport_webhook_events.last_error
        else null
      end,
      retry_after = case
        when public.proofport_webhook_events.status in ('processed','ignored','failed')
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

create or replace function public.proofport_mark_paystack_webhook_retry(
  p_payload_sha256 text,
  p_error text,
  p_retry_after_seconds integer default 30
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
  set status=case when attempt_count >= max_attempts then 'failed' else 'retry' end,
      last_error=left(coalesce(nullif(trim(p_error),''),'Temporary payment processing failure'),1000),
      processing_detail=left(coalesce(nullif(trim(p_error),''),'Temporary payment processing failure'),1000),
      retry_after=case when attempt_count >= max_attempts then null
        else now() + make_interval(secs => greatest(15,least(coalesce(p_retry_after_seconds,30),3600))) end,
      processed_at=case when attempt_count >= max_attempts then now() else null end
  where payload_sha256=p_payload_sha256 and status not in ('processed','ignored','failed')
  returning * into event_row;

  if not found then
    select * into event_row from public.proofport_webhook_events
    where payload_sha256=p_payload_sha256;
  end if;
  if not found then raise exception 'Paystack webhook receipt was not found'; end if;

  return jsonb_build_object(
    'id',event_row.id,
    'status',event_row.status,
    'attempt_count',event_row.attempt_count,
    'max_attempts',event_row.max_attempts,
    'retry_after',event_row.retry_after
  );
end;
$$;

revoke all on function public.proofport_record_paystack_webhook_event(text,text,text) from public,anon,authenticated;
grant execute on function public.proofport_record_paystack_webhook_event(text,text,text) to service_role;
revoke all on function public.proofport_mark_paystack_webhook_retry(text,text,integer) from public,anon,authenticated;
grant execute on function public.proofport_mark_paystack_webhook_retry(text,text,integer) to service_role;

-- Keep the existing service-role payment finaliser signature, but let a
-- pre-recorded receipt be updated in place without counting a single delivery
-- twice. Direct finaliser tests still create a ledger row when none exists.
create or replace function public.proofport_finalize_paystack_payment(
  p_reference text,
  p_transaction_id text,
  p_payload_sha256 text,
  p_event_name text,
  p_amount_minor bigint,
  p_currency text,
  p_customer_email text,
  p_customer_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  payment_row public.proofport_payment_attempts%rowtype;
  event_id uuid;
  period_begin timestamptz;
  period_finish timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role is required';
  end if;
  if p_event_name <> 'charge.success'
     or p_reference is null
     or p_transaction_id is null
     or p_payload_sha256 is null
     or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid verified Paystack event';
  end if;

  insert into public.proofport_webhook_events(
    provider,payload_sha256,event_name,reference,status,attempt_count
  )
  values ('paystack',p_payload_sha256,p_event_name,p_reference,'received',1)
  on conflict (payload_sha256) do nothing;

  select id into event_id
  from public.proofport_webhook_events
  where payload_sha256=p_payload_sha256
  for update;

  select * into payment_row
  from public.proofport_payment_attempts
  where reference = p_reference and provider = 'paystack'
  for update;

  if not found then
    update public.proofport_webhook_events
    set status='ignored', processing_detail='No matching ProofPort payment attempt',
        last_error=null, retry_after=null, processed_at=now()
    where id=event_id;
    return jsonb_build_object('success',false,'reason','unknown_reference');
  end if;

  if payment_row.status = 'succeeded' then
    update public.proofport_webhook_events
    set status='processed', processing_detail='Payment already applied',
        last_error=null, retry_after=null, processed_at=now()
    where id=event_id;
    return jsonb_build_object('success',true,'duplicate',true);
  end if;

  if payment_row.status <> 'pending' then
    update public.proofport_webhook_events
    set status='ignored', processing_detail='Payment attempt is not pending',
        last_error=null, retry_after=null, processed_at=now()
    where id=event_id;
    return jsonb_build_object('success',false,'reason','attempt_not_pending');
  end if;

  if p_amount_minor <> payment_row.amount_minor
     or upper(coalesce(p_currency,'')) <> payment_row.currency
     or lower(coalesce(p_customer_email,'')) <> lower(payment_row.customer_email) then
    update public.proofport_payment_attempts
    set status='failed', error_code='verified_transaction_mismatch', updated_at=now()
    where id=payment_row.id;
    update public.proofport_webhook_events
    set status='failed', processing_detail='Verified amount, currency or customer did not match the stored attempt',
        last_error='Verified amount, currency or customer mismatch', retry_after=null, processed_at=now()
    where id=event_id;
    return jsonb_build_object('success',false,'reason','transaction_mismatch');
  end if;

  period_begin := now();
  period_finish := period_begin + make_interval(days => (
    select billing_period_days from public.proofport_plan_catalog
    where plan_key=payment_row.plan_key
  ));

  update public.proofport_payment_attempts
  set status='succeeded',
      provider_transaction_id=p_transaction_id,
      provider_customer_ref=p_customer_code,
      period_start=period_begin,
      period_end=period_finish,
      paid_at=now(),
      updated_at=now()
  where id=payment_row.id;

  update public.proofport_subscriptions
  set plan_key=payment_row.plan_key,
      status='active',
      provider='paystack',
      provider_customer_ref=p_customer_code,
      provider_subscription_ref=null,
      current_period_start=period_begin,
      current_period_end=period_finish,
      updated_at=now()
  where workspace_id=payment_row.workspace_id;

  update public.proofport_webhook_events
  set status='processed', processing_detail='Verified Paystack transaction applied',
      last_error=null, retry_after=null, processed_at=now()
  where id=event_id;

  return jsonb_build_object('success',true,'reference',p_reference,'period_end',period_finish);
end;
$$;

revoke all on function public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text) from public,anon,authenticated;
grant execute on function public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text) to service_role;

comment on table public.proofport_webhook_events is
  'ProofPort Paystack signed webhook receipt ledger. Stores payload hashes and minimal transaction metadata, never raw payment payloads. Signed receipts are persisted before verification; transient failures have bounded retry status.';
comment on function public.proofport_record_paystack_webhook_event(text,text,text) is
  'Service-role-only durable receipt registration after Paystack signature validation. Deduplicates by SHA-256 and retains terminal event states.';
comment on function public.proofport_mark_paystack_webhook_retry(text,text,integer) is
  'Service-role-only bounded retry/dead-letter transition for a verified Paystack webhook receipt.';
commit;
