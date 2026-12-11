-- Paystack durable receipt, idempotency, retry and terminal-state test.
-- No provider call or payment occurs. All synthetic ledger entries roll back.
begin;

select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claims','{"role":"service_role"}',true);

do $test$
declare
  first_receipt jsonb;
  duplicate_receipt jsonb;
  retry_result jsonb;
  dead_letter jsonb;
  terminal_receipt jsonb;
  i integer;
begin
  first_receipt := public.proofport_record_paystack_webhook_event(
    repeat('b',64),'charge.success','PP-QA-WEBHOOK-RECEIPT'
  );
  if first_receipt->>'status' <> 'received'
     or (first_receipt->>'attempt_count')::integer <> 1
     or (first_receipt->>'terminal')::boolean then
    raise exception 'Initial receipt was not stored as attempt one';
  end if;

  duplicate_receipt := public.proofport_record_paystack_webhook_event(
    repeat('b',64),'charge.success','PP-QA-WEBHOOK-RECEIPT'
  );
  if duplicate_receipt->>'status' <> 'received'
     or (duplicate_receipt->>'attempt_count')::integer <> 2 then
    raise exception 'Duplicate delivery was not deduplicated/count-recorded correctly';
  end if;

  retry_result := public.proofport_mark_paystack_webhook_retry(
    repeat('b',64),'Synthetic provider timeout',60
  );
  if retry_result->>'status' <> 'retry'
     or (retry_result->>'attempt_count')::integer <> 2
     or (retry_result->>'retry_after') is null then
    raise exception 'Transient failure did not enter bounded retry state';
  end if;

  -- Provider redelivery increments attempts, but does not create extra ledger rows.
  for i in 1..6 loop
    perform public.proofport_record_paystack_webhook_event(
      repeat('b',64),'charge.success','PP-QA-WEBHOOK-RECEIPT'
    );
  end loop;

  dead_letter := public.proofport_mark_paystack_webhook_retry(
    repeat('b',64),'Synthetic retry exhaustion',3600
  );
  if dead_letter->>'status' <> 'failed'
     or (dead_letter->>'attempt_count')::integer <> 8
     or (dead_letter->>'retry_after') is not null then
    raise exception 'Retry exhaustion did not enter the terminal failed state';
  end if;

  terminal_receipt := public.proofport_record_paystack_webhook_event(
    repeat('b',64),'charge.success','PP-QA-WEBHOOK-RECEIPT'
  );
  if terminal_receipt->>'status' <> 'failed'
     or (terminal_receipt->>'attempt_count')::integer <> 8
     or (terminal_receipt->>'terminal')::boolean is not true then
    raise exception 'Terminal event was reopened by a later duplicate delivery';
  end if;

  if (select count(*) from public.proofport_webhook_events where payload_sha256=repeat('b',64)) <> 1 then
    raise exception 'Duplicate delivery created more than one webhook receipt';
  end if;
end
$test$;

rollback;
