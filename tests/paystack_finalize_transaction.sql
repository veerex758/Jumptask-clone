-- Paystack finalizer transaction integration test; no external network or real charge.
-- Synthetic user, payment attempt and temporary price change are rolled back.
begin;
insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('56565656-5656-4656-8656-565656565656','authenticated','authenticated','paystack-test@example.invalid',now(),
'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Paystack Test Supplier"}'::jsonb,now(),now());
select set_config('proofport.payment_test.workspace_id',
 (select workspace_id::text from public.workspace_members where user_id='56565656-5656-4656-8656-565656565656' and role='owner' limit 1),true);
update public.proofport_plan_catalog set amount_minor=123400,currency='NGN',billing_period_days=30,is_active=true,updated_at=now() where plan_key='supplier';
insert into public.proofport_payment_attempts(workspace_id,created_by,provider,reference,plan_key,amount_minor,currency,customer_email,status)
values(current_setting('proofport.payment_test.workspace_id')::uuid,'56565656-5656-4656-8656-565656565656','paystack',
'PP-QA-FINALIZER-56565656','supplier',123400,'NGN','paystack-test@example.invalid','pending');
select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select public.proofport_finalize_paystack_payment('PP-QA-FINALIZER-56565656','999001',repeat('a',64),'charge.success',123400,'NGN','paystack-test@example.invalid','CUS_QA_56565656') as first_finalize;
select public.proofport_finalize_paystack_payment('PP-QA-FINALIZER-56565656','999001',repeat('a',64),'charge.success',123400,'NGN','paystack-test@example.invalid','CUS_QA_56565656') as duplicate_finalize;
select jsonb_build_object(
 'payment_status',(select status from public.proofport_payment_attempts where reference='PP-QA-FINALIZER-56565656'),
 'payment_status_expected','succeeded',
 'subscription_plan',(select plan_key from public.proofport_subscriptions where workspace_id=current_setting('proofport.payment_test.workspace_id')::uuid),
 'subscription_plan_expected','supplier',
 'subscription_status',(select status from public.proofport_subscriptions where workspace_id=current_setting('proofport.payment_test.workspace_id')::uuid),
 'subscription_status_expected','active',
 'webhook_event_status',(select status from public.proofport_webhook_events where payload_sha256=repeat('a',64)),
 'webhook_event_status_expected','processed',
 'webhook_attempt_count',(select attempt_count from public.proofport_webhook_events where payload_sha256=repeat('a',64)),
 'webhook_attempt_count_expected',2
) as proofport_payment_finalizer_results;
rollback;
