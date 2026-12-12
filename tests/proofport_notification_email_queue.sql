-- ProofPort opt-in notification email queue: channel separation, leases, retries and replay.
-- Uses two synthetic accounts and a fake email address; sends no message. Every write rolls back.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('96969696-9696-4969-8969-969696969696','authenticated','authenticated','proofport-email-owner@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Email Queue Owner"}'::jsonb,now(),now()),
 ('97979797-9797-4979-8979-979797979797','authenticated','authenticated','proofport-email-member@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Email Queue Member"}'::jsonb,now(),now());

select set_config('proofport.email.workspace',
 (select workspace_id::text from public.workspace_members
  where user_id='96969696-9696-4969-8969-969696969696' and role='owner' limit 1),true);

insert into public.profiles(id,email,display_name)
values
 ('96969696-9696-4969-8969-969696969696','proofport-email-owner@example.invalid','Email Queue Owner'),
 ('97979797-9797-4979-8979-979797979797','proofport-email-member@example.invalid','Email Queue Member')
on conflict(id) do update set email=excluded.email,display_name=excluded.display_name;

insert into public.workspace_members(workspace_id,user_id,role)
values(current_setting('proofport.email.workspace')::uuid,'97979797-9797-4979-8979-979797979797','member');

insert into public.proofport_notification_preferences(workspace_id,user_id,in_app_enabled,email_enabled)
values
 (current_setting('proofport.email.workspace')::uuid,'96969696-9696-4969-8969-969696969696',false,false),
 (current_setting('proofport.email.workspace')::uuid,'97979797-9797-4979-8979-979797979797',false,true);

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path)
values('notify-email-test-doc',current_setting('proofport.email.workspace')::uuid,
 'Email-only notification evidence.pdf',12,'application/pdf',
 current_setting('proofport.email.workspace')||'/notify-email-test/file.pdf');

do $$
begin
  if (select count(*) from public.proofport_notifications
      where entity_type='document' and entity_id='notify-email-test-doc'
        and user_id='97979797-9797-4979-8979-979797979797'
        and in_app_enabled=false) <> 1 then
    raise exception 'Email-only preference did not create a non-in-app notification';
  end if;
  if exists(select 1 from public.proofport_notifications
      where entity_type='document' and entity_id='notify-email-test-doc'
        and user_id='96969696-9696-4969-8969-969696969696') then
    raise exception 'A member with all channels disabled received the event';
  end if;
  if (select count(*) from public.proofport_notification_deliveries
      where user_id='97979797-9797-4979-8979-979797979797') <> 1 then
    raise exception 'Email-enabled recipient did not receive one durable delivery job';
  end if;
end;
$$;

set local role service_role;
select set_config('request.jwt.claims','{"role":"service_role"}',true);

do $$
declare
  v_job record;
  v_count integer;
  v_result jsonb;
  v_status text;
begin
  select * into v_job
  from public.proofport_claim_notification_email_deliveries(10,180);

  if not found or v_job.recipient_email <> 'proofport-email-member@example.invalid'
     or v_job.attempt_count <> 1 then
    raise exception 'First service-role email claim was not correctly populated';
  end if;
  v_result := public.proofport_begin_notification_email_attempt(v_job.delivery_id);
  if v_result->>'allowed' <> 'true' then
    raise exception 'First provider attempt was not permitted';
  end if;

  select count(*) into v_count from public.proofport_claim_notification_email_deliveries(10,180);
  if v_count <> 0 then raise exception 'A second worker claimed an email with an active lease'; end if;

  update public.proofport_notification_deliveries
  set processing_lease_until=now()-interval '1 second'
  where id=v_job.delivery_id;

  select * into v_job from public.proofport_claim_notification_email_deliveries(10,180);
  if not found or v_job.attempt_count <> 2 then raise exception 'Expired email lease was not reclaimed'; end if;
  v_result := public.proofport_begin_notification_email_attempt(v_job.delivery_id);
  if v_result->>'allowed' <> 'true' then raise exception 'Retry inside provider idempotency window was rejected'; end if;

  v_result := public.proofport_mark_notification_email_retry(v_job.delivery_id,'Synthetic transient Resend failure',30);
  if v_result->>'status' <> 'queued' then raise exception 'Transient email failure was not queued for retry'; end if;
  update public.proofport_notification_deliveries
  set next_attempt_at=now()
  where id=v_job.delivery_id;

  select * into v_job from public.proofport_claim_notification_email_deliveries(10,180);
  if not found or v_job.attempt_count <> 3 then raise exception 'Queued email retry could not be claimed'; end if;
  v_result := public.proofport_begin_notification_email_attempt(v_job.delivery_id);
  if v_result->>'allowed' <> 'true' then raise exception 'Second retry inside provider idempotency window was rejected'; end if;

  update public.proofport_notification_deliveries
  set attempt_count=max_attempts
  where id=v_job.delivery_id;

  v_result := public.proofport_mark_notification_email_retry(v_job.delivery_id,'Synthetic retry exhaustion',30);
  if v_result->>'status' <> 'failed' then raise exception 'Email retry exhaustion did not dead-letter'; end if;

  v_result := public.proofport_replay_failed_notification_email(v_job.delivery_id);
  if v_result->>'status' <> 'queued' or (v_result->>'manual_replay_count')::integer <> 1 then
    raise exception 'Email dead-letter replay did not reset the queue safely';
  end if;

  select * into v_job from public.proofport_claim_notification_email_deliveries(10,180);
  if not found or v_job.attempt_count <> 1 then raise exception 'Replayed email could not be claimed'; end if;

  v_result := public.proofport_mark_notification_email_sent(v_job.delivery_id,'resend_synthetic_message_id');
  if v_result->>'status' <> 'sent' then raise exception 'Email delivery could not be marked sent'; end if;

  select status into v_status from public.proofport_notification_deliveries where id=v_job.delivery_id;
  if v_status <> 'sent' then raise exception 'Email delivery final state was not persisted'; end if;

  insert into public.proofport_notifications(
    workspace_id,user_id,notification_type,title,message,in_app_enabled
  ) values (
    current_setting('proofport.email.workspace')::uuid,
    '97979797-9797-4979-8979-979797979797',
    'document_uploaded','Idempotency window test','No message is sent by this regression.',false
  );
  insert into public.proofport_notification_deliveries(
    notification_id,workspace_id,user_id
  )
  select id,workspace_id,user_id
  from public.proofport_notifications
  where user_id='97979797-9797-4979-8979-979797979797'
    and notification_type='document_uploaded' and title='Idempotency window test';

  select * into v_job from public.proofport_claim_notification_email_deliveries(10,180);
  if not found then raise exception 'The second synthetic email row could not be claimed'; end if;
  update public.proofport_notification_deliveries
  set last_provider_attempt_at=now()-interval '24 hours'
  where id=v_job.delivery_id;

  v_result := public.proofport_begin_notification_email_attempt(v_job.delivery_id);
  if v_result->>'allowed' <> 'false' or v_result->>'reason' <> 'provider_idempotency_window_expired' then
    raise exception 'A provider attempt older than the safety window was not blocked';
  end if;

  begin
    perform public.proofport_replay_failed_notification_email(v_job.delivery_id);
    raise exception 'A stale provider attempt was incorrectly allowed to replay after the idempotency window';
  exception when others then
    if sqlerrm not like 'Email replay is unavailable:%' then raise; end if;
  end;

  insert into public.proofport_notifications(
    workspace_id,user_id,notification_type,title,message,in_app_enabled
  ) values (
    current_setting('proofport.email.workspace')::uuid,
    '97979797-9797-4979-8979-979797979797',
    'document_uploaded','Opt-out after claim test','No message is sent by this regression.',false
  );
  insert into public.proofport_notification_deliveries(notification_id,workspace_id,user_id)
  select id,workspace_id,user_id
  from public.proofport_notifications
  where user_id='97979797-9797-4979-8979-979797979797'
    and title='Opt-out after claim test';

  select * into v_job from public.proofport_claim_notification_email_deliveries(10,180);
  if not found then raise exception 'The opt-out race test email could not be claimed'; end if;
  update public.proofport_notification_preferences
  set email_enabled=false
  where workspace_id=current_setting('proofport.email.workspace')::uuid
    and user_id='97979797-9797-4979-8979-979797979797';

  v_result := public.proofport_begin_notification_email_attempt(v_job.delivery_id);
  if v_result->>'allowed' <> 'false' or v_result->>'status' <> 'suppressed' then
    raise exception 'Opt-out after queue claim did not suppress the pending email';
  end if;

  update public.proofport_notification_preferences
  set email_enabled=true
  where workspace_id=current_setting('proofport.email.workspace')::uuid
    and user_id='97979797-9797-4979-8979-979797979797';

  perform set_config('proofport.email.results',
    jsonb_build_object(
      'email_only_notification_created',true,
      'disabled_channels_excluded',true,
      'first_claim_attempt',1,
      'second_concurrent_claims',v_count,
      'expired_lease_reclaimed_attempt',2,
      'transient_failure_retried',true,
      'retry_exhaustion_dead_lettered',true,
      'manual_replay_count',1,
      'replayed_first_attempt',1,
      'stale_provider_attempt_blocked',true,
      'stale_manual_replay_blocked',true,
      'opt_out_after_claim_suppresses_send',true,
      'final_state',v_status
    )::text,true);
end;
$$;

select current_setting('proofport.email.results')::jsonb as proofport_notification_email_queue_results;
reset role;
rollback;
