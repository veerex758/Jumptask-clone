-- ProofPort Paystack lease, concurrent claim, stale recovery and dead-letter replay regression.
-- Synthetic receipt only; all writes are rolled back.
begin;
set local role service_role;
select set_config('request.jwt.claims','{"role":"service_role"}',true);

do $$
declare
  v_hash text := 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  v_claim record;
  v_receipt jsonb;
  v_retry jsonb;
  v_replay jsonb;
  v_status text;
  v_attempt integer;
  v_replay_count integer;
  v_lease_until timestamptz;
  v_empty_count integer;
begin
  v_receipt := public.proofport_record_paystack_webhook_event(v_hash,'charge.success','pp-recovery-test');
  if v_receipt->>'status' <> 'received' or (v_receipt->>'attempt_count')::integer <> 1 then
    raise exception 'Initial synthetic Paystack receipt was not recorded as expected: %',v_receipt;
  end if;

  select * into v_claim
  from public.proofport_claim_paystack_webhook_events(v_hash,1,180,false);
  if not found or v_claim.attempt_count <> 1 then
    raise exception 'Initial webhook delivery did not claim its own receipt without double counting';
  end if;

  select count(*) into v_empty_count
  from public.proofport_claim_paystack_webhook_events(v_hash,1,180,true);
  if v_empty_count <> 0 then
    raise exception 'A second worker claimed a receipt with an active lease';
  end if;

  v_receipt := public.proofport_record_paystack_webhook_event(v_hash,'charge.success','pp-recovery-test');
  if v_receipt->>'status' <> 'processing' or (v_receipt->>'attempt_count')::integer <> 1 then
    raise exception 'A duplicate delivery changed an in-flight receipt: %',v_receipt;
  end if;

  update public.proofport_webhook_events
  set processing_lease_until=now()-interval '1 second'
  where payload_sha256=v_hash;

  select * into v_claim
  from public.proofport_claim_paystack_webhook_events(v_hash,1,180,true);
  if not found or v_claim.attempt_count <> 2 then
    raise exception 'An expired processing lease was not reclaimed with a bounded attempt increment';
  end if;

  update public.proofport_webhook_events
  set attempt_count=max_attempts
  where payload_sha256=v_hash;

  v_retry := public.proofport_mark_paystack_webhook_retry(v_hash,'Synthetic recovery retry exhaustion',30);
  if v_retry->>'status' <> 'failed' then
    raise exception 'Retry exhaustion did not move the receipt to dead-letter state: %',v_retry;
  end if;

  select status,attempt_count,processing_lease_until,manual_replay_count
  into v_status,v_attempt,v_lease_until,v_replay_count
  from public.proofport_webhook_events
  where payload_sha256=v_hash;
  if v_status <> 'failed' or v_lease_until is not null then
    raise exception 'Terminal transition did not clear the processing lease';
  end if;

  v_replay := public.proofport_replay_failed_paystack_webhook(v_hash);
  if v_replay->>'status' <> 'retry'
     or (v_replay->>'attempt_count')::integer <> 1
     or (v_replay->>'manual_replay_count')::integer <> 1 then
    raise exception 'Service-role manual replay did not reset bounded retry state: %',v_replay;
  end if;

  select * into v_claim
  from public.proofport_claim_paystack_webhook_events(v_hash,1,180,true);
  if not found or v_claim.attempt_count <> 2 then
    raise exception 'Replayed dead-letter event could not be claimed again at the next bounded attempt';
  end if;

  select jsonb_build_object(
    'initial_attempt',1,
    'duplicate_delivery_kept_processing',true,
    'second_concurrent_claims',v_empty_count,
    'expired_lease_reclaimed_attempt',2,
    'retry_exhaustion_status','failed',
    'manual_replay_status',v_replay->>'status',
    'manual_replay_count',(v_replay->>'manual_replay_count')::integer,
    'replayed_attempt',v_claim.attempt_count
  ) into v_receipt;
  perform set_config('proofport.test.webhook_recovery_result',v_receipt::text,true);
end;
$$;

select current_setting('proofport.test.webhook_recovery_result')::jsonb as proofport_webhook_recovery_results;
reset role;
rollback;
