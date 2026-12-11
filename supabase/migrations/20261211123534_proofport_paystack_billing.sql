-- ProofPort-only Paystack plan catalogue, checkout attempts and verified webhook ledger.
-- This migration does not read or modify any commerce_* table or payment flow.

create table if not exists public.proofport_plan_catalog (
  plan_key text primary key check (plan_key in ('supplier','team','consultant')),
  display_name text not null,
  description text not null default '',
  amount_minor bigint,
  currency text not null default 'NGN' check (currency ~ '^[A-Z]{3}$'),
  billing_period_days integer not null default 30 check (billing_period_days between 1 and 366),
  is_active boolean not null default false,
  updated_at timestamptz not null default now(),
  constraint proofport_plan_amount_positive check (amount_minor is null or amount_minor > 0),
  constraint proofport_plan_active_requires_price check (not is_active or amount_minor is not null)
);

insert into public.proofport_plan_catalog(plan_key,display_name,description,amount_minor,currency,billing_period_days,is_active)
values
 ('supplier','Supplier','For a single supplier business with expanded document and checklist limits.',null,'NGN',30,false),
 ('team','Business team','For a supplier team with shared preparation workflows.',null,'NGN',30,false),
 ('consultant','Consultant','For consultants managing multiple supplier workspaces.',null,'NGN',30,false)
on conflict (plan_key) do nothing;

create table if not exists public.proofport_payment_attempts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  provider text not null default 'paystack' check (provider = 'paystack'),
  reference text not null unique,
  plan_key text not null references public.proofport_plan_catalog(plan_key),
  amount_minor bigint not null check (amount_minor > 0),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  customer_email text not null,
  status text not null default 'pending' check (status in ('pending','succeeded','failed','expired')),
  provider_transaction_id text unique,
  provider_customer_ref text,
  period_start timestamptz,
  period_end timestamptz,
  error_code text,
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists proofport_payment_attempts_workspace_created_idx
  on public.proofport_payment_attempts(workspace_id, created_at desc);

create table if not exists public.proofport_webhook_events (
  id uuid primary key default gen_random_uuid(),
  provider text not null default 'paystack' check (provider = 'paystack'),
  payload_sha256 text not null unique check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  event_name text not null,
  reference text,
  status text not null default 'received' check (status in ('received','processed','ignored','failed')),
  attempt_count integer not null default 1 check (attempt_count > 0),
  processing_detail text,
  received_at timestamptz not null default now(),
  processed_at timestamptz
);

alter table public.proofport_plan_catalog enable row level security;
alter table public.proofport_payment_attempts enable row level security;
alter table public.proofport_webhook_events enable row level security;

drop policy if exists proofport_plan_catalog_read on public.proofport_plan_catalog;
create policy proofport_plan_catalog_read
on public.proofport_plan_catalog for select to authenticated
using (true);

drop policy if exists proofport_payment_attempts_owner_read on public.proofport_payment_attempts;
create policy proofport_payment_attempts_owner_read
on public.proofport_payment_attempts for select to authenticated
using (
  exists (
    select 1 from public.workspace_members wm
    where wm.workspace_id = proofport_payment_attempts.workspace_id
      and wm.user_id = (select auth.uid())
      and wm.role in ('owner','admin')
  )
);

-- No client-side insert/update/delete policy is created for payments or webhook events.
grant select on public.proofport_plan_catalog to authenticated;
grant select on public.proofport_payment_attempts to authenticated;
revoke insert, update, delete, truncate, references, trigger on public.proofport_plan_catalog from anon, authenticated;
revoke insert, update, delete, truncate, references, trigger on public.proofport_payment_attempts from anon, authenticated;
revoke all on public.proofport_webhook_events from anon, authenticated;
grant select, insert, update on public.proofport_plan_catalog to service_role;
grant select, insert, update, delete on public.proofport_payment_attempts to service_role;
grant select, insert, update, delete on public.proofport_webhook_events to service_role;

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
     or p_payload_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid verified Paystack event';
  end if;

  insert into public.proofport_webhook_events(
    provider,payload_sha256,event_name,reference,status,attempt_count
  )
  values ('paystack',p_payload_sha256,p_event_name,p_reference,'received',1)
  on conflict (payload_sha256)
  do update set attempt_count = public.proofport_webhook_events.attempt_count + 1
  returning id into event_id;

  select * into payment_row
  from public.proofport_payment_attempts
  where reference = p_reference and provider = 'paystack'
  for update;

  if not found then
    update public.proofport_webhook_events
    set status='ignored', processing_detail='No matching ProofPort payment attempt', processed_at=now()
    where id=event_id;
    return jsonb_build_object('success',false,'reason','unknown_reference');
  end if;

  if payment_row.status = 'succeeded' then
    update public.proofport_webhook_events
    set status='processed', processing_detail='Payment already applied', processed_at=now()
    where id=event_id;
    return jsonb_build_object('success',true,'duplicate',true);
  end if;

  if payment_row.status <> 'pending' then
    update public.proofport_webhook_events
    set status='ignored', processing_detail='Payment attempt is not pending', processed_at=now()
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
    set status='failed', processing_detail='Verified amount, currency or customer did not match the stored attempt', processed_at=now()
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
  set status='processed', processing_detail='Verified Paystack transaction applied', processed_at=now()
  where id=event_id;

  return jsonb_build_object('success',true,'reference',p_reference,'period_end',period_finish);
end;
$$;

revoke all on function public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text) from public, anon, authenticated;
grant execute on function public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text) to service_role;

comment on table public.proofport_plan_catalog is
  'ProofPort-only plan catalogue. Paid plans remain inactive until approved prices and Paystack test credentials are configured.';
comment on table public.proofport_payment_attempts is
  'ProofPort Paystack checkout attempts. Browser clients may read own-workspace attempts but cannot create or update them.';
comment on table public.proofport_webhook_events is
  'ProofPort Paystack webhook idempotency ledger. Service-role only; stores hashes and outcomes, not raw payment payloads.';
comment on function public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text) is
  'Service-role-only atomic payment finalizer. Called only after server-side Paystack signature and transaction verification.';
