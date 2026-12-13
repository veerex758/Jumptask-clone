-- Preserve the webhook ledger's existing minimum attempt_count of one on operator replay.
begin;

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
      attempt_count=1,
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

comment on function public.proofport_replay_failed_paystack_webhook(text) is
  'Allows at most three explicit service-role replays of a dead-lettered Paystack charge.success receipt. Each replay window begins at attempt one.';
commit;
