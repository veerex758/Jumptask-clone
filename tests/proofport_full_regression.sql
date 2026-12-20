-- PROOFPORT DATABASE ACCEPTANCE SUITE
-- Target ONLY an isolated local Supabase/PostgreSQL database initialized from this repository's migrations.
-- Never run this synthetic-write suite against any hosted database, including staging or production.
-- Run as a local database operator with permission to switch to service_role for test assertions.
-- Data-mutating sections use synthetic fixtures and their own BEGIN/ROLLBACK transactions.
-- Other sections are read-only schema, privilege, index, RLS and Storage policy assertions.
-- Do not remove or change ROLLBACK statements. No Commerce/Aivanta data is referenced.
-- A successful run means all included SQL assertions completed without exception.


-- ============================================================================
-- 01. ai_usage_quota.sql
-- ============================================================================
-- Test the per-user/per-workspace rolling-hour AI quota.
-- This uses no external AI request and rolls back its synthetic user/usage rows.
begin;
insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('78787878-7878-4787-8787-787878787878','authenticated','authenticated','proofport-ai-quota@example.invalid',now(),
'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"AI Quota Test"}'::jsonb,now(),now());
select set_config('proofport.ai_quota.workspace_id',
 (select workspace_id::text from public.workspace_members where user_id='78787878-7878-4787-8787-787878787878' and role='owner' limit 1),true);
select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select set_config(
 'proofport.ai_quota.first_allowed',
 public.proofport_claim_ai_request(current_setting('proofport.ai_quota.workspace_id')::uuid,'78787878-7878-4787-8787-787878787878',1)::text,
 true
);
select set_config(
 'proofport.ai_quota.second_allowed',
 public.proofport_claim_ai_request(current_setting('proofport.ai_quota.workspace_id')::uuid,'78787878-7878-4787-8787-787878787878',1)::text,
 true
);
select jsonb_build_object(
 'first_request_allowed',current_setting('proofport.ai_quota.first_allowed')::boolean,
 'first_request_expected',true,
 'second_request_allowed',current_setting('proofport.ai_quota.second_allowed')::boolean,
 'second_request_expected',false,
 'stored_usage_count',(select count(*) from public.proofport_ai_usage where workspace_id=current_setting('proofport.ai_quota.workspace_id')::uuid and user_id='78787878-7878-4787-8787-787878787878'),
 'stored_usage_count_expected',1
) as proofport_ai_quota_test;

rollback;


-- ============================================================================
-- 02. onboarding_signup_flow.sql
-- ============================================================================
-- End-to-end database onboarding smoke test.
-- Creates a synthetic Auth user, checks signup triggers, writes a supplier profile
-- and buyer checklist as that user, confirms tenant isolation, and rolls back.
begin;

insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('12121212-1212-4121-8121-121212121212','authenticated','authenticated','proofport-onboard-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Onboarding Supplier A"}'::jsonb,now(),now()),
 ('34343434-3434-4434-8434-343434343434','authenticated','authenticated','proofport-onboard-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Onboarding Supplier B"}'::jsonb,now(),now());

select set_config('proofport.onboarding.workspace_a',
 (select workspace_id::text from public.workspace_members where user_id='12121212-1212-4121-8121-121212121212' and role='owner' limit 1),true);
select set_config('proofport.onboarding.workspace_b',
 (select workspace_id::text from public.workspace_members where user_id='34343434-3434-4434-8434-343434343434' and role='owner' limit 1),true);

set local role authenticated;
select set_config('request.jwt.claim.sub','12121212-1212-4121-8121-121212121212',true);
select set_config('request.jwt.claims','{"sub":"12121212-1212-4121-8121-121212121212","role":"authenticated"}',true);

insert into public.supplier_profiles(id,workspace_id,business_name,registration_ref,offering,sector,country,currency)
values ('onboarding-profile-a',current_setting('proofport.onboarding.workspace_a')::uuid,'Onboarding Supplier A','RC-TEST-2026','Office supplies','Retail & trade','Nigeria','NGN');

insert into public.procurement_checklists(id,workspace_id,buyer,opportunity,reviewed_on,source)
values ('onboarding-checklist-a',current_setting('proofport.onboarding.workspace_a')::uuid,'Synthetic Buyer','Supplier prequalification',current_date,'Synthetic QA notice');

insert into public.procurement_requirements(id,workspace_id,checklist_id,label,sort_order)
values ('onboarding-req-a',current_setting('proofport.onboarding.workspace_a')::uuid,'onboarding-checklist-a','Business registration evidence',0);

select set_config('proofport.onboarding.created_profile',
 (select count(*)::text from public.supplier_profiles where id='onboarding-profile-a'),true);
select set_config('proofport.onboarding.created_checklist',
 (select count(*)::text from public.procurement_checklists where id='onboarding-checklist-a'),true);
select set_config('proofport.onboarding.created_requirement',
 (select count(*)::text from public.procurement_requirements where id='onboarding-req-a'),true);
select set_config('proofport.onboarding.default_subscription',
 (select count(*)::text from public.proofport_subscriptions where workspace_id=current_setting('proofport.onboarding.workspace_a')::uuid and plan_key='free' and status='free'),true);
select set_config('proofport.onboarding.created_workspace',
 (select count(*)::text from public.workspaces w join public.workspace_members wm on wm.workspace_id=w.id where w.id=current_setting('proofport.onboarding.workspace_a')::uuid and wm.user_id=auth.uid() and wm.role='owner'),true);

select set_config('request.jwt.claim.sub','34343434-3434-4434-8434-343434343434',true);
select set_config('request.jwt.claims','{"sub":"34343434-3434-4434-8434-343434343434","role":"authenticated"}',true);

select jsonb_build_object(
 'signup_created_workspace',current_setting('proofport.onboarding.created_workspace')::int,
 'signup_created_workspace_expected',1,
 'signup_created_free_plan',current_setting('proofport.onboarding.default_subscription')::int,
 'signup_created_free_plan_expected',1,
 'profile_create_as_owner',current_setting('proofport.onboarding.created_profile')::int,
 'profile_create_expected',1,
 'checklist_create_as_owner',current_setting('proofport.onboarding.created_checklist')::int,
 'checklist_create_expected',1,
 'requirement_create_as_owner',current_setting('proofport.onboarding.created_requirement')::int,
 'requirement_create_expected',1,
 'cross_tenant_supplier_profile_read',(select count(*)::int from public.supplier_profiles where id='onboarding-profile-a'),
 'cross_tenant_supplier_profile_read_expected',0,
 'cross_tenant_checklist_read',(select count(*)::int from public.procurement_checklists where id='onboarding-checklist-a'),
 'cross_tenant_checklist_read_expected',0
) as proofport_onboarding_flow_results;

rollback;


-- ============================================================================
-- 03. paystack_finalize_transaction.sql
-- Paystack finalizer transaction integration test; no external network or real charge.
-- Synthetic user, payment attempt and temporary price change are rolled back.
-- Verifies that a second finalization is explicitly identified as a duplicate and
-- cannot extend/reset the active subscription period or create another receipt.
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

do $test$
declare
  first_result jsonb;
  duplicate_result jsonb;
  first_period_start timestamptz;
  first_period_end timestamptz;
  duplicate_period_start timestamptz;
  duplicate_period_end timestamptz;
  active_plan_key text;
  active_status text;
  after_mismatch_period_start timestamptz;
  after_mismatch_period_end timestamptz;
  after_mismatch_plan_key text;
  after_mismatch_status text;
begin
  first_result := public.proofport_finalize_paystack_payment(
    'PP-QA-FINALIZER-56565656','999001',repeat('a',64),'charge.success',
    123400,'NGN','paystack-test@example.invalid','CUS_QA_56565656'
  );
  if first_result->>'success' <> 'true' or first_result ? 'duplicate' then
    raise exception 'First valid payment finalization did not apply exactly once: %', first_result;
  end if;

  select current_period_start,current_period_end
  into first_period_start,first_period_end
  from public.proofport_subscriptions
  where workspace_id=current_setting('proofport.payment_test.workspace_id')::uuid;

  duplicate_result := public.proofport_finalize_paystack_payment(
    'PP-QA-FINALIZER-56565656','999001',repeat('a',64),'charge.success',
    123400,'NGN','paystack-test@example.invalid','CUS_QA_56565656'
  );
  if duplicate_result->>'success' <> 'true'
     or duplicate_result->>'duplicate' <> 'true' then
    raise exception 'Second finalization was not safely identified as duplicate: %', duplicate_result;
  end if;

  select current_period_start,current_period_end,plan_key,status
  into duplicate_period_start,duplicate_period_end,active_plan_key,active_status
  from public.proofport_subscriptions
  where workspace_id=current_setting('proofport.payment_test.workspace_id')::uuid;

  if first_period_start is distinct from duplicate_period_start
     or first_period_end is distinct from duplicate_period_end then
    raise exception 'Duplicate finalization changed the subscription billing period';
  end if;

  if (select count(*) from public.proofport_payment_attempts
      where reference='PP-QA-FINALIZER-56565656' and status='succeeded') <> 1 then
    raise exception 'Duplicate finalization changed or duplicated the successful payment attempt';
  end if;

  if (select count(*) from public.proofport_webhook_events
      where payload_sha256=repeat('a',64) and status='processed') <> 1 then
    raise exception 'Duplicate finalization created more than one processed webhook receipt';
  end if;

  -- A verified response must also match the persisted attempt's amount,
  -- currency and customer email before the subscription can be activated.
  insert into public.proofport_payment_attempts(
    workspace_id,created_by,provider,reference,plan_key,amount_minor,currency,customer_email,status
  ) values
    (current_setting('proofport.payment_test.workspace_id')::uuid,
     '56565656-5656-4656-8656-565656565656','paystack',
     'PP-QA-AMOUNT-MISMATCH-56565656','supplier',123400,'NGN','paystack-test@example.invalid','pending'),
    (current_setting('proofport.payment_test.workspace_id')::uuid,
     '56565656-5656-4656-8656-565656565656','paystack',
     'PP-QA-CURRENCY-MISMATCH-56565656','supplier',123400,'NGN','paystack-test@example.invalid','pending'),
    (current_setting('proofport.payment_test.workspace_id')::uuid,
     '56565656-5656-4656-8656-565656565656','paystack',
     'PP-QA-CUSTOMER-MISMATCH-56565656','supplier',123400,'NGN','paystack-test@example.invalid','pending');

  if public.proofport_finalize_paystack_payment(
      'PP-QA-AMOUNT-MISMATCH-56565656','999002',repeat('b',64),'charge.success',
      123399,'NGN','paystack-test@example.invalid',null
    )->>'reason' <> 'transaction_mismatch' then
    raise exception 'Amount mismatch was not rejected';
  end if;

  if public.proofport_finalize_paystack_payment(
      'PP-QA-CURRENCY-MISMATCH-56565656','999003',repeat('c',64),'charge.success',
      123400,'USD','paystack-test@example.invalid',null
    )->>'reason' <> 'transaction_mismatch' then
    raise exception 'Currency mismatch was not rejected';
  end if;

  if public.proofport_finalize_paystack_payment(
      'PP-QA-CUSTOMER-MISMATCH-56565656','999004',repeat('d',64),'charge.success',
      123400,'NGN','different-customer@example.invalid',null
    )->>'reason' <> 'transaction_mismatch' then
    raise exception 'Customer mismatch was not rejected';
  end if;

  if (select count(*) from public.proofport_payment_attempts
      where reference in (
        'PP-QA-AMOUNT-MISMATCH-56565656',
        'PP-QA-CURRENCY-MISMATCH-56565656',
        'PP-QA-CUSTOMER-MISMATCH-56565656'
      )
      and status='failed'
      and error_code='verified_transaction_mismatch') <> 3 then
    raise exception 'Payment mismatch cases did not move all three attempts to failed';
  end if;

  if (select count(*) from public.proofport_webhook_events
      where payload_sha256 in (repeat('b',64),repeat('c',64),repeat('d',64))
        and status='failed') <> 3 then
    raise exception 'Payment mismatch receipts were not all marked failed';
  end if;

  select current_period_start,current_period_end,plan_key,status
  into after_mismatch_period_start,after_mismatch_period_end,after_mismatch_plan_key,after_mismatch_status
  from public.proofport_subscriptions
  where workspace_id=current_setting('proofport.payment_test.workspace_id')::uuid;

  if after_mismatch_period_start is distinct from first_period_start
     or after_mismatch_period_end is distinct from first_period_end
     or after_mismatch_plan_key is distinct from active_plan_key
     or after_mismatch_status is distinct from active_status then
    raise exception 'A mismatched payment changed the existing subscription';
  end if;
end
$test$;

select jsonb_build_object(
 'duplicate_finalization_result','success=true, duplicate=true',
 'subscription_period_unchanged',true,
 'single_successful_payment_attempt',(select count(*)=1 from public.proofport_payment_attempts where reference='PP-QA-FINALIZER-56565656' and status='succeeded'),
 'single_processed_webhook_receipt',(select count(*)=1 from public.proofport_webhook_events where payload_sha256=repeat('a',64) and status='processed')
) as proofport_payment_idempotency_results;

rollback;


-- 04. paystack_webhook_receipt.sql
-- ============================================================================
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


-- ============================================================================
-- 05. proofport_billing_grants.sql
-- ============================================================================
-- Regression checks for least-privilege ProofPort billing access.
-- Safe to run in a SQL editor or CI database: read-only assertions only.
do $$
declare
  role_name text;
  table_name text;
  privilege_name text;
begin
  -- Subscriptions: signed-in members may read their own workspace via RLS;
  -- anonymous clients receive no access and browser clients cannot mutate.
  if has_table_privilege('anon', 'public.proofport_subscriptions', 'SELECT')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'INSERT')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'UPDATE')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'DELETE')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'TRUNCATE')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'REFERENCES')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'TRIGGER')
     or has_table_privilege('anon', 'public.proofport_subscriptions', 'MAINTAIN') then
    raise exception 'anon has unexpected privileges on proofport_subscriptions';
  end if;

  if not has_table_privilege('authenticated', 'public.proofport_subscriptions', 'SELECT') then
    raise exception 'authenticated must retain SELECT on proofport_subscriptions';
  end if;

  foreach privilege_name in array array['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']
  loop
    if has_table_privilege('authenticated', 'public.proofport_subscriptions', privilege_name) then
      raise exception 'authenticated retains unexpected % on proofport_subscriptions', privilege_name;
    end if;
  end loop;

  -- Payment attempts are visible only to authenticated workspace members
  -- through the existing RLS predicate; anonymous access is never needed.
  if has_table_privilege('anon', 'public.proofport_payment_attempts', 'SELECT')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'INSERT')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'UPDATE')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'DELETE')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'TRUNCATE')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'REFERENCES')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'TRIGGER')
     or has_table_privilege('anon', 'public.proofport_payment_attempts', 'MAINTAIN') then
    raise exception 'anon has unexpected privileges on proofport_payment_attempts';
  end if;

  if not has_table_privilege('authenticated', 'public.proofport_payment_attempts', 'SELECT') then
    raise exception 'authenticated must retain SELECT on proofport_payment_attempts';
  end if;

  foreach privilege_name in array array['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']
  loop
    if has_table_privilege('authenticated', 'public.proofport_payment_attempts', privilege_name) then
      raise exception 'authenticated retains unexpected % on proofport_payment_attempts', privilege_name;
    end if;
  end loop;

  -- Plan catalogue is public-readable, but only SELECT is needed by clients.
  foreach role_name in array array['anon','authenticated']
  loop
    if not has_table_privilege(role_name, 'public.proofport_plan_catalog', 'SELECT') then
      raise exception '% must retain SELECT on proofport_plan_catalog', role_name;
    end if;
    foreach privilege_name in array array['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']
    loop
      if has_table_privilege(role_name, 'public.proofport_plan_catalog', privilege_name) then
        raise exception '% retains unexpected % on proofport_plan_catalog', role_name, privilege_name;
      end if;
    end loop;
  end loop;
end;
$$;


-- ============================================================================
-- 06. proofport_business_profile_fields.sql
-- ============================================================================
-- Read-only column presence checks for the expanded ProofPort profile.
select jsonb_object_agg(column_name, data_type) as expanded_profile_columns
from information_schema.columns
where table_schema='public' and table_name='supplier_profiles'
  and column_name in ('legal_name','industry_category','state','city','street_address',
    'contact_email','telephone','website','identification_details','logo_storage_path');


-- ============================================================================
-- 07. proofport_checklist_completion_rules.sql
-- ============================================================================
-- ProofPort configurable checklist completion database integration test.
-- Creates synthetic Auth/workspace rows and rolls every change back.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values (
  '93939393-9393-4939-8939-939393939393',
  'authenticated','authenticated','proofport-checklist-rules@example.invalid',now(),
  '{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"Checklist Rules Test"}'::jsonb,
  now(),now()
);

select set_config(
  'proofport.checklist_rules.workspace_id',
  (select workspace_id::text from public.workspace_members
   where user_id='93939393-9393-4939-8939-939393939393' and role='owner' limit 1),
  true
);

set local role authenticated;
select set_config('request.jwt.claim.sub','93939393-9393-4939-8939-939393939393',true);
select set_config('request.jwt.claims','{"sub":"93939393-9393-4939-8939-939393939393","role":"authenticated"}',true);

insert into public.procurement_checklists(
  id,workspace_id,buyer,opportunity,reviewed_on,source
) values (
  'checklist-rules-db-test',
  current_setting('proofport.checklist_rules.workspace_id')::uuid,
  'Synthetic buyer','Completion rule test',current_date,'Rollback-only database test'
);

do $test$
declare
  actual record;
begin
  select minimum_completion_percent,include_optional_requirements,allow_expiring_soon
  into actual
  from public.procurement_checklists
  where id='checklist-rules-db-test';

  if actual.minimum_completion_percent <> 100
     or actual.include_optional_requirements is distinct from false
     or actual.allow_expiring_soon is distinct from false then
    raise exception 'New checklist defaults do not preserve strict completion policy';
  end if;
end
$test$;

update public.procurement_checklists
set minimum_completion_percent=75,
    include_optional_requirements=true,
    allow_expiring_soon=true
where id='checklist-rules-db-test';

do $test$
declare
  actual record;
begin
  select minimum_completion_percent,include_optional_requirements,allow_expiring_soon
  into actual
  from public.procurement_checklists
  where id='checklist-rules-db-test';

  if actual.minimum_completion_percent <> 75
     or actual.include_optional_requirements is distinct from true
     or actual.allow_expiring_soon is distinct from true then
    raise exception 'Valid per-checklist completion options did not persist';
  end if;
end
$test$;

do $test$
begin
  begin
    update public.procurement_checklists
    set minimum_completion_percent=0
    where id='checklist-rules-db-test';
    raise exception 'Out-of-range completion target unexpectedly succeeded';
  exception when check_violation then
    null;
  end;
end
$test$;

reset role;
rollback;


-- ============================================================================
-- 08. proofport_document_fingerprint_uniqueness.sql
-- ============================================================================
-- ProofPort workspace-level SHA-256 uniqueness regression.
-- Synthetic users, workspaces and documents are rolled back.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('94949494-9494-4949-8949-949494949494','authenticated','authenticated','proofport-hash-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Hash Supplier A"}'::jsonb,now(),now()),
 ('95959595-9595-4959-8959-959595959595','authenticated','authenticated','proofport-hash-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Hash Supplier B"}'::jsonb,now(),now());

select set_config('proofport.hash.workspace_a',
 (select workspace_id::text from public.workspace_members where user_id='94949494-9494-4949-8949-949494949494' and role='owner' limit 1),true);
select set_config('proofport.hash.workspace_b',
 (select workspace_id::text from public.workspace_members where user_id='95959595-9595-4959-8959-959595959595' and role='owner' limit 1),true);

set local role authenticated;
select set_config('request.jwt.claim.sub','94949494-9494-4949-8949-949494949494',true);
select set_config('request.jwt.claims','{"sub":"94949494-9494-4949-8949-949494949494","role":"authenticated"}',true);

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path,content_sha256)
values ('hash-test-a1',current_setting('proofport.hash.workspace_a')::uuid,'Evidence A.pdf',5,'application/pdf',
 current_setting('proofport.hash.workspace_a')||'/hash-test/a1.pdf',repeat('c',64));

do $test$
begin
  begin
    insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path,content_sha256)
    values ('hash-test-a2',current_setting('proofport.hash.workspace_a')::uuid,'Same bytes other name.pdf',5,'application/pdf',
     current_setting('proofport.hash.workspace_a')||'/hash-test/a2.pdf',repeat('c',64));
    raise exception 'Duplicate same-workspace fingerprint unexpectedly succeeded';
  exception when unique_violation then
    null;
  end;
end
$test$;

select set_config('request.jwt.claim.sub','95959595-9595-4959-8959-959595959595',true);
select set_config('request.jwt.claims','{"sub":"95959595-9595-4959-8959-959595959595","role":"authenticated"}',true);

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path,content_sha256)
values ('hash-test-b1',current_setting('proofport.hash.workspace_b')::uuid,'Same bytes other business.pdf',5,'application/pdf',
 current_setting('proofport.hash.workspace_b')||'/hash-test/b1.pdf',repeat('c',64));

do $test$
begin
  -- The second tenant can create the same fingerprint, while RLS hides
  -- the first tenant's row from this authenticated session.
  if (select count(*) from public.documents where content_sha256=repeat('c',64)) <> 1
     or not exists (
       select 1 from public.documents
       where id='hash-test-b1'
         and workspace_id=current_setting('proofport.hash.workspace_b')::uuid
         and content_sha256=repeat('c',64)
     )
     or exists (select 1 from public.documents where id='hash-test-a1') then
    raise exception 'Same bytes in separate workspaces must be allowed and tenant-isolated';
  end if;
  begin
    update public.documents set content_sha256='invalid-hash'
    where id='hash-test-b1';
    raise exception 'Malformed SHA-256 fingerprint unexpectedly succeeded';
  exception when check_violation then
    null;
  end;
end
$test$;

rollback;


-- ============================================================================
-- 09. proofport_fk_indexes.sql
-- ============================================================================
-- Read-only checks for the three ProofPort foreign-key covering indexes.
select jsonb_build_object(
  'ai_usage_user_id_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_ai_usage' and indexname='proofport_ai_usage_user_id_idx'
  ),
  'payment_attempts_created_by_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_payment_attempts' and indexname='proofport_payment_attempts_created_by_idx'
  ),
  'payment_attempts_plan_key_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_payment_attempts' and indexname='proofport_payment_attempts_plan_key_idx'
  ),
  'requirement_review_events_actor_id_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_requirement_review_events'
      and indexname='proofport_requirement_review_events_actor_id_idx'
  ),
  'requirement_reviews_requirement_id_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_requirement_reviews'
      and indexname='proofport_requirement_reviews_requirement_id_idx'
  ),
  'requirement_reviews_reviewed_by_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_requirement_reviews'
      and indexname='proofport_requirement_reviews_reviewed_by_idx'
  )
) as proofport_fk_index_checks;


-- ============================================================================
-- 10. proofport_lifecycle.sql
-- ============================================================================
-- ProofPort lifecycle integration test.
-- Synthetic accounts and all test data are removed by the final ROLLBACK.
-- Run only as a database administrator in the Supabase SQL editor/MCP.

begin;

insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('71717171-7171-4717-8717-717171717171','authenticated','authenticated','proofport-life-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Lifecycle A"}'::jsonb,now(),now()),
 ('72727272-7272-4727-8727-727272727272','authenticated','authenticated','proofport-life-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Lifecycle B"}'::jsonb,now(),now());

select set_config('proofport.life.workspace_a',
  (select workspace_id::text from public.workspace_members where user_id='71717171-7171-4717-8717-717171717171' and role='owner' limit 1),true);
select set_config('proofport.life.workspace_b',
  (select workspace_id::text from public.workspace_members where user_id='72727272-7272-4727-8727-727272727272' and role='owner' limit 1),true);

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,category,storage_path,expiry_date)
values
 ('life-a-doc',current_setting('proofport.life.workspace_a')::uuid,'Lifecycle A expiring evidence.pdf',1,'application/pdf','Business registration',
  current_setting('proofport.life.workspace_a')||'/life-a-doc/v1.pdf',current_date + 3),
 ('life-b-doc',current_setting('proofport.life.workspace_b')::uuid,'Lifecycle B private evidence.pdf',1,'application/pdf','Business registration',
  current_setting('proofport.life.workspace_b')||'/life-b-doc/v1.pdf',current_date + 40);

-- Initial insert should create version 1; replacing the private object path creates version 2.
select set_config('request.jwt.claim.sub','71717171-7171-4717-8717-717171717171',true);
select set_config('request.jwt.claims','{"sub":"71717171-7171-4717-8717-717171717171","role":"authenticated"}',true);
set local role authenticated;
update public.documents
set storage_path=workspace_id::text||'/'||id||'/versions/v2.pdf', size_bytes=2
where workspace_id=current_setting('proofport.life.workspace_a')::uuid and id='life-a-doc';
reset role;



-- Issue as workspace A owner and record the ID in a transaction-local setting.
set local role authenticated;
with issued as (
  insert into public.proofport_vendor_passports(workspace_id,created_by,snapshot)
  values (current_setting('proofport.life.workspace_a')::uuid,'71717171-7171-4717-8717-717171717171','{"business":{"name":"Lifecycle A"}}')
  returning id
)
select set_config('proofport.life.passport_id',(select id::text from issued),true);

update public.proofport_vendor_passports
set status='revoked', revoked_at=now(), revoked_by='71717171-7171-4717-8717-717171717171', revoke_reason='Lifecycle SQL test'
where id=current_setting('proofport.life.passport_id')::uuid;
reset role;

do $$
begin
  if (select status from public.proofport_vendor_passports where id=current_setting('proofport.life.passport_id')::uuid) <> 'revoked' then
    raise exception 'Vendor Passport was not revoked';
  end if;
end $$;

-- Add tenant B's passport under the administrator role for the negative isolation check.
insert into public.proofport_vendor_passports(workspace_id,created_by,snapshot)
values (current_setting('proofport.life.workspace_b')::uuid,'72727272-7272-4727-8727-727272727272','{"business":{"name":"Lifecycle B"}}');

-- Tenant A must not read tenant B passport/version rows or the worker-only job table.
set local role authenticated;
select set_config('request.jwt.claim.sub','71717171-7171-4717-8717-717171717171',true);
select set_config('request.jwt.claims','{"sub":"71717171-7171-4717-8717-717171717171","role":"authenticated"}',true);
select set_config('proofport.life.cross_passports',
  (select count(*)::text from public.proofport_vendor_passports where workspace_id=current_setting('proofport.life.workspace_b')::uuid),true);
select set_config('proofport.life.cross_versions',
  (select count(*)::text from public.proofport_document_versions where document_id='life-b-doc'),true);
select set_config('proofport.life.jobs_select_granted',
  has_table_privilege('authenticated','public.proofport_notification_jobs','SELECT')::text,true);
reset role;

-- Service role can execute the durable worker; it generates an in-app alert only.
set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select proofport_private.run_expiry_notification_worker(100) as processed_jobs;
reset role;

-- Another tenant cannot read A's personal notification inbox.
set local role authenticated;
select set_config('request.jwt.claim.sub','72727272-7272-4727-8727-727272727272',true);
select set_config('request.jwt.claims','{"sub":"72727272-7272-4727-8727-727272727272","role":"authenticated"}',true);
select set_config('proofport.life.cross_notifications',
  (select count(*)::text from public.proofport_notifications where workspace_id=current_setting('proofport.life.workspace_a')::uuid and user_id='71717171-7171-4717-8717-717171717171'),true);
reset role;



select jsonb_build_object(
 'document_version',(select version_number from public.documents where id='life-a-doc'),
 'document_version_rows',(select count(*) from public.proofport_document_versions where document_id='life-a-doc'),
 'passport_revoked',(select status='revoked' from public.proofport_vendor_passports where id=current_setting('proofport.life.passport_id')::uuid),
 'tenant_b_passports_visible_to_a',current_setting('proofport.life.cross_passports')::int,
 'tenant_b_versions_visible_to_a',current_setting('proofport.life.cross_versions')::int,
 'notification_jobs_select_granted',current_setting('proofport.life.jobs_select_granted')::boolean,
 'passport_snapshot_update_granted',has_column_privilege('authenticated','public.proofport_vendor_passports','snapshot','UPDATE'),
 'tenant_a_notifications_visible_to_b',current_setting('proofport.life.cross_notifications')::int,
 'expiry_notification_created',exists(select 1 from public.proofport_notifications where workspace_id=current_setting('proofport.life.workspace_a')::uuid and document_id='life-a-doc' and notification_type='expires_in_7_days')
) as proofport_lifecycle_test_results;

rollback;


-- ============================================================================
-- 11. proofport_membership_security.sql
-- ============================================================================
-- ProofPort workspace membership security test.
-- Synthetic accounts and workspaces are rolled back at the end.

begin;
insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('73737373-7373-4737-8737-737373737373','authenticated','authenticated','proofport-member-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Member Test A"}'::jsonb,now(),now()),
 ('74747474-7474-4747-8747-747474747474','authenticated','authenticated','proofport-member-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Member Test B"}'::jsonb,now(),now());

select set_config('proofport.member.workspace_a',
  (select workspace_id::text from public.workspace_members where user_id='73737373-7373-4737-8737-737373737373' and role='owner' limit 1),true);
select set_config('proofport.member.workspace_b',
  (select workspace_id::text from public.workspace_members where user_id='74747474-7474-4747-8747-747474747474' and role='owner' limit 1),true);

-- This fixture tests the paid multi-workspace allowance.
update public.proofport_subscriptions
set plan_key='consultant',status='active',current_period_end=now()+interval '30 days'
where workspace_id=current_setting('proofport.member.workspace_a')::uuid;

set local role authenticated;
select set_config('request.jwt.claim.sub','73737373-7373-4737-8737-737373737373',true);
select set_config('request.jwt.claims','{"sub":"73737373-7373-4737-8737-737373737373","role":"authenticated"}',true);

select set_config('proofport.member.own_membership_rows',
  (select count(*)::text from public.workspace_members where user_id='73737373-7373-4737-8737-737373737373'),true);
select set_config('proofport.member.cross_membership_rows',
  (select count(*)::text from public.workspace_members where user_id='74747474-7474-4747-8747-747474747474'),true);
select set_config('proofport.member.insert_granted',
  has_table_privilege('authenticated','public.workspace_members','INSERT')::text,true);
select set_config('proofport.member.update_granted',
  has_table_privilege('authenticated','public.workspace_members','UPDATE')::text,true);
select set_config('proofport.member.delete_granted',
  has_table_privilege('authenticated','public.workspace_members','DELETE')::text,true);
select set_config('proofport.member.create_workspace_rpc_granted',
  has_function_privilege('authenticated','public.proofport_create_workspace(text)','EXECUTE')::text,true);
select set_config('proofport.member.created_workspace',
  public.proofport_create_workspace('Secondary supplier workspace')::text,true);
reset role;

do $$
begin
  if current_setting('proofport.member.own_membership_rows')::int <> 1 then
    raise exception 'Member should be able to read their own workspace membership';
  end if;
  if current_setting('proofport.member.cross_membership_rows')::int <> 0 then
    raise exception 'Member can read another user workspace membership';
  end if;
  if current_setting('proofport.member.insert_granted')::boolean
     or current_setting('proofport.member.update_granted')::boolean
     or current_setting('proofport.member.delete_granted')::boolean then
    raise exception 'Authenticated users must not directly write workspace membership rows';
  end if;
  if not current_setting('proofport.member.create_workspace_rpc_granted')::boolean then
    raise exception 'Authenticated user workspace creation RPC is not executable';
  end if;
  if not exists (
    select 1 from public.workspace_members
    where workspace_id=current_setting('proofport.member.created_workspace')::uuid
      and user_id='73737373-7373-4737-8737-737373737373'
      and role='owner'
  ) then
    raise exception 'Authenticated owner-scoped workspace creation RPC did not create owner membership';
  end if;
end $$;

select jsonb_build_object(
 'own_membership_rows',current_setting('proofport.member.own_membership_rows')::int,
 'cross_membership_rows',current_setting('proofport.member.cross_membership_rows')::int,
 'direct_insert_granted',current_setting('proofport.member.insert_granted')::boolean,
 'direct_update_granted',current_setting('proofport.member.update_granted')::boolean,
 'direct_delete_granted',current_setting('proofport.member.delete_granted')::boolean,
 'owner_scoped_create_workspace_rpc_granted',current_setting('proofport.member.create_workspace_rpc_granted')::boolean,
 'created_workspace_owner_membership',exists(select 1 from public.workspace_members where workspace_id=current_setting('proofport.member.created_workspace')::uuid and user_id='73737373-7373-4737-8737-737373737373' and role='owner')
) as proofport_membership_security_results;
rollback;


-- ============================================================================
-- 12. proofport_portfolio_isolation.sql
-- ============================================================================
-- Run as a database administrator in the Supabase SQL editor.
-- Synthetic users, workspaces and subscription rows are rolled back.
begin;

insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
  ('77777777-7777-4777-8777-777777777777','authenticated','authenticated','pp-multi-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi A"}'::jsonb,now(),now()),
  ('88888888-8888-4888-8888-888888888888','authenticated','authenticated','pp-multi-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort Multi B"}'::jsonb,now(),now());

set local role authenticated;
select set_config('request.jwt.claim.sub','77777777-7777-4777-8777-777777777777',true);
select set_config('request.jwt.claims','{"sub":"77777777-7777-4777-8777-777777777777","role":"authenticated"}',true);

-- The fixture account has an active paid subscription before creating its
-- second owned workspace, which is subject to the account-level cap.
reset role;
update public.proofport_subscriptions
set plan_key='consultant',status='active',current_period_end=now()+interval '30 days'
where workspace_id in (
  select wm.workspace_id from public.workspace_members wm
  where wm.user_id='77777777-7777-4777-8777-777777777777' and wm.role='owner'
);
set local role authenticated;
-- Create the second business through the same RPC used by the application.
select public.proofport_create_workspace('Consultant client two');

-- Capture user A's isolated results before changing the JWT identity.
select set_config('proofport.test.second_workspace_id',
  (select id::text from public.workspaces where owner_id=auth.uid() and name='Consultant client two' limit 1),true);
select set_config('proofport.test.consultant_memberships',
  (select count(*)::text from public.workspace_members where user_id=auth.uid()),true);
select set_config('proofport.test.consultant_visible_subscriptions',
  (select count(*)::text from public.proofport_subscriptions s join public.workspace_members m on m.workspace_id=s.workspace_id where m.user_id=auth.uid()),true);
select set_config('proofport.test.signup_default_subscription_rows',
  (select count(*)::text from public.proofport_subscriptions s join public.workspaces w on w.id=s.workspace_id where w.owner_id=auth.uid() and w.name <> 'Consultant client two'),true);

-- Switch to a different authenticated tenant.
select set_config('request.jwt.claim.sub','88888888-8888-4888-8888-888888888888',true);
select set_config('request.jwt.claims','{"sub":"88888888-8888-4888-8888-888888888888","role":"authenticated"}',true);

select jsonb_build_object(
  'consultant_memberships',current_setting('proofport.test.consultant_memberships')::int,
  'consultant_memberships_expected',2,
  'consultant_visible_subscriptions',current_setting('proofport.test.consultant_visible_subscriptions')::int,
  'consultant_visible_subscriptions_expected',2,
  'signup_default_subscription_rows',current_setting('proofport.test.signup_default_subscription_rows')::int,
  'signup_default_subscription_rows_expected',1,
  'cross_tenant_membership_visibility',(select count(*)::int from public.workspace_members where workspace_id=current_setting('proofport.test.second_workspace_id')::uuid),
  'cross_tenant_membership_visibility_expected',0,
  'cross_tenant_subscription_visibility',(select count(*)::int from public.proofport_subscriptions where workspace_id=current_setting('proofport.test.second_workspace_id')::uuid),
  'cross_tenant_subscription_visibility_expected',0
) as proofport_portfolio_isolation_results;

rollback;


-- ============================================================================
-- 13. proofport_requirement_review_flow.sql
-- ============================================================================
-- ProofPort requirement-review RPC integration test.
-- Synthetic accounts/checklist data are rolled back. Run as SQL administrator.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('91919191-9191-4919-8919-919191919191','authenticated','authenticated','proofport-review-a@example.invalid',now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"full_name":"Review Owner A"}'::jsonb,now(),now()),
 ('92929292-9292-4929-8929-929292929292','authenticated','authenticated','proofport-review-b@example.invalid',now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"full_name":"Review Member B"}'::jsonb,now(),now());

select set_config('proofport.review.workspace_a',
  (select workspace_id::text from public.workspace_members where user_id='91919191-9191-4919-8919-919191919191' and role='owner' limit 1),true);
select set_config('proofport.review.workspace_b',
  (select workspace_id::text from public.workspace_members where user_id='92929292-9292-4929-8929-929292929292' and role='owner' limit 1),true);
select set_config('proofport.review.checklist_id','review-flow-checklist-a',true);
select set_config('proofport.review.requirement_id','review-flow-requirement-a',true);

insert into public.procurement_checklists(id,workspace_id,buyer,opportunity,reviewed_on,source)
values (
 current_setting('proofport.review.checklist_id'),
 current_setting('proofport.review.workspace_a')::uuid,
 'Synthetic Buyer','Synthetic Review Opportunity',current_date,'Synthetic review test'
);
insert into public.procurement_requirements(id,workspace_id,checklist_id,label,sort_order,is_mandatory)
values (
 current_setting('proofport.review.requirement_id'),
 current_setting('proofport.review.workspace_a')::uuid,
 current_setting('proofport.review.checklist_id'),
 'Synthetic registration evidence',1,true
);

-- Owner cannot mark Matched until a document belonging to this workspace is linked.
set local role authenticated;
select set_config('request.jwt.claim.sub','91919191-9191-4919-8919-919191919191',true);
select set_config('request.jwt.claims','{"sub":"91919191-9191-4919-8919-919191919191","role":"authenticated"}',true);
do $review_guard$
begin
  begin
    perform public.proofport_set_requirement_review(
      current_setting('proofport.review.workspace_a')::uuid,
      current_setting('proofport.review.requirement_id'),
      'Matched','Checked against synthetic buyer clause 4.'
    );
    raise exception 'Matched without a linked document unexpectedly succeeded';
  exception when others then
    if sqlerrm = 'Matched without a linked document unexpectedly succeeded' then raise; end if;
    if sqlerrm not ilike '%document must be linked%' then raise; end if;
  end;
end $review_guard$;
reset role;

insert into public.documents(
  id,workspace_id,name,size_bytes,mime_type,category,issuer,issue_date,expiry_date,note,storage_path
) values (
  'review-flow-document-a',
  current_setting('proofport.review.workspace_a')::uuid,
  'Synthetic registration certificate.pdf',128,'application/pdf',
  'Business registration','Synthetic issuer',current_date,current_date+365,
  'Synthetic document for the requirement review integration test',
  current_setting('proofport.review.workspace_a')||'/review-flow-document-a/Synthetic-registration-certificate.pdf'
);
insert into public.checklist_requirement_documents(workspace_id,requirement_id,document_id)
values (
  current_setting('proofport.review.workspace_a')::uuid,
  current_setting('proofport.review.requirement_id'),
  'review-flow-document-a'
);

-- A linked, non-expired workspace document permits the reasoned review.
set local role authenticated;
select set_config('request.jwt.claim.sub','91919191-9191-4919-8919-919191919191',true);
select set_config('request.jwt.claims','{"sub":"91919191-9191-4919-8919-919191919191","role":"authenticated"}',true);
select public.proofport_set_requirement_review(
 current_setting('proofport.review.workspace_a')::uuid,
 current_setting('proofport.review.requirement_id'),
 'Matched','Checked against synthetic buyer clause 4.'
);
select set_config('proofport.review.matched_visible',
  (select count(*)::text from public.proofport_requirement_reviews
   where requirement_id=current_setting('proofport.review.requirement_id') and status='Matched'),true);

-- Expired evidence must not receive a Matched override, even through direct RPC.
reset role;
update public.documents set expiry_date=current_date-1 where id='review-flow-document-a';
set local role authenticated;
select set_config('request.jwt.claim.sub','91919191-9191-4919-8919-919191919191',true);
select set_config('request.jwt.claims','{"sub":"91919191-9191-4919-8919-919191919191","role":"authenticated"}',true);
do $expired_guard$
begin
  begin
    perform public.proofport_set_requirement_review(
      current_setting('proofport.review.workspace_a')::uuid,
      current_setting('proofport.review.requirement_id'),
      'Matched','Expired evidence should be rejected by the database.'
    );
    raise exception 'Matched with expired evidence unexpectedly succeeded';
  exception when others then
    if sqlerrm = 'Matched with expired evidence unexpectedly succeeded' then raise; end if;
    if sqlerrm not ilike '%expired business document%' then raise; end if;
  end;
end
$expired_guard$;
reset role;
update public.documents set expiry_date=current_date+365 where id='review-flow-document-a';
set local role authenticated;
select set_config('request.jwt.claim.sub','91919191-9191-4919-8919-919191919191',true);
select set_config('request.jwt.claims','{"sub":"91919191-9191-4919-8919-919191919191","role":"authenticated"}',true);
select public.proofport_set_requirement_review(
 current_setting('proofport.review.workspace_a')::uuid,
 current_setting('proofport.review.requirement_id'),
 null,'Evidence mapping changed; previous review is cleared.'
);
select set_config('proofport.review.current_override_cleared',
  (select count(*)::text from public.proofport_requirement_reviews
   where requirement_id=current_setting('proofport.review.requirement_id')),true);
select set_config('proofport.review.owner_events',
  (select count(*)::text from public.proofport_requirement_review_events
   where requirement_id=current_setting('proofport.review.requirement_id')),true);
reset role;

-- Tenant B cannot read A's review history or invoke A's review RPC.
set local role authenticated;
select set_config('request.jwt.claim.sub','92929292-9292-4929-8929-929292929292',true);
select set_config('request.jwt.claims','{"sub":"92929292-9292-4929-8929-929292929292","role":"authenticated"}',true);
select set_config('proofport.review.cross_tenant_event_rows',
  (select count(*)::text from public.proofport_requirement_review_events
   where workspace_id=current_setting('proofport.review.workspace_a')::uuid),true);
do $$
begin
  begin
    perform public.proofport_set_requirement_review(
      current_setting('proofport.review.workspace_a')::uuid,
      current_setting('proofport.review.requirement_id'),
      'Matched','Unauthorised cross-tenant test attempt.'
    );
    raise exception 'Cross-tenant review RPC unexpectedly succeeded';
  exception when others then
    if sqlerrm = 'Cross-tenant review RPC unexpectedly succeeded' then raise; end if;
    if sqlerrm not ilike '%do not have permission%' then raise; end if;
  end;
  perform set_config('proofport.review.cross_tenant_rpc_denied','true',true);
end $$;
reset role;

-- Deleting the requirement/checklist must not erase immutable review events.
delete from public.procurement_checklists
where id=current_setting('proofport.review.checklist_id');

select set_config('proofport.review.events_after_delete',
  (select count(*)::text from public.proofport_requirement_review_events
   where workspace_id=current_setting('proofport.review.workspace_a')::uuid
     and requirement_id=current_setting('proofport.review.requirement_id')),true);
select set_config('proofport.review.label_after_delete',
  (select requirement_label from public.proofport_requirement_review_events
   where workspace_id=current_setting('proofport.review.workspace_a')::uuid
     and requirement_id=current_setting('proofport.review.requirement_id')
   order by created_at desc limit 1),true);

do $$
begin
  if current_setting('proofport.review.matched_visible')::int <> 1 then
    raise exception 'Authenticated owner could not read its Matched review';
  end if;
  if current_setting('proofport.review.current_override_cleared')::int <> 0 then
    raise exception 'Clearing a manual review did not remove the current override';
  end if;
  if current_setting('proofport.review.owner_events')::int <> 2 then
    raise exception 'Both review changes were not recorded in audit history';
  end if;
  if current_setting('proofport.review.cross_tenant_event_rows')::int <> 0 then
    raise exception 'Another tenant can read review history';
  end if;
  if current_setting('proofport.review.cross_tenant_rpc_denied') <> 'true' then
    raise exception 'Cross-tenant review RPC was not rejected';
  end if;
  if current_setting('proofport.review.events_after_delete')::int <> 2 then
    raise exception 'Deleting a checklist erased the requirement review history';
  end if;
  if current_setting('proofport.review.label_after_delete') <> 'Synthetic registration evidence' then
    raise exception 'Review history did not preserve its requirement label';
  end if;
  if has_table_privilege('authenticated','public.proofport_requirement_reviews','INSERT')
     or has_table_privilege('authenticated','public.proofport_requirement_review_events','INSERT') then
    raise exception 'Authenticated clients can directly insert review/audit rows';
  end if;
end $$;

select jsonb_build_object(
 'owner_can_mark_matched',current_setting('proofport.review.matched_visible')::int=1,
 'manual_override_cleared',current_setting('proofport.review.current_override_cleared')::int=0,
 'review_events_written',current_setting('proofport.review.owner_events')::int,
 'cross_tenant_event_visibility',current_setting('proofport.review.cross_tenant_event_rows')::int,
 'cross_tenant_rpc_denied',current_setting('proofport.review.cross_tenant_rpc_denied')='true',
 'events_preserved_after_delete',current_setting('proofport.review.events_after_delete')::int,
 'requirement_label_preserved',current_setting('proofport.review.label_after_delete'),
 'client_direct_insert_denied',not has_table_privilege('authenticated','public.proofport_requirement_reviews','INSERT')
   and not has_table_privilege('authenticated','public.proofport_requirement_review_events','INSERT')
) as proofport_requirement_review_flow_results;

rollback;


-- ============================================================================
-- 14. proofport_requirement_reviews.sql
-- ============================================================================
-- Read-only schema and privilege checks for ProofPort requirement reviews.
select jsonb_build_object(
  'checklist_fields', (
    select count(*) = 4 from information_schema.columns
    where table_schema='public' and table_name='procurement_checklists'
      and column_name in ('description','validity_rule','additional_conditions','status')
  ),
  'requirement_fields', (
    select count(*) = 3 from information_schema.columns
    where table_schema='public' and table_name='procurement_requirements'
      and column_name in ('is_mandatory','validity_rule','additional_conditions')
  ),
  'reviews_rls', (
    select relrowsecurity from pg_class where oid='public.proofport_requirement_reviews'::regclass
  ),
  'events_rls', (
    select relrowsecurity from pg_class where oid='public.proofport_requirement_review_events'::regclass
  ),
  'authenticated_cannot_insert_review', not has_table_privilege('authenticated','public.proofport_requirement_reviews','INSERT'),
  'authenticated_cannot_insert_event', not has_table_privilege('authenticated','public.proofport_requirement_review_events','INSERT'),
  'authenticated_can_execute_rpc', has_function_privilege('authenticated','public.proofport_set_requirement_review(uuid,text,text,text)','EXECUTE'),
  'anon_cannot_execute_rpc', not has_function_privilege('anon','public.proofport_set_requirement_review(uuid,text,text,text)','EXECUTE')
) as requirement_review_checks;


-- ============================================================================
-- 15. proofport_activity_notifications.sql
-- ============================================================================
-- ProofPort workspace activity notification preference and trigger test.
-- Synthetic auth/workspace/document rows are fully rolled back.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('96969696-9696-4969-8969-969696969696','authenticated','authenticated','proofport-notify-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Notification Owner"}'::jsonb,now(),now());

select set_config('proofport.notify.workspace_a',
 (select workspace_id::text from public.workspace_members where user_id='96969696-9696-4969-8969-969696969696' and role='owner' limit 1),true);

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('97979797-9797-4979-8979-979797979797','authenticated','authenticated','proofport-notify-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Notification Member"}'::jsonb,now(),now());

insert into public.workspace_members(workspace_id,user_id,role)
values(current_setting('proofport.notify.workspace_a')::uuid,'97979797-9797-4979-8979-979797979797','member');

insert into public.proofport_notification_preferences(workspace_id,user_id,in_app_enabled,email_enabled)
values(current_setting('proofport.notify.workspace_a')::uuid,'96969696-9696-4969-8969-969696969696',false,false);

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path)
values('notify-test-doc-a1',current_setting('proofport.notify.workspace_a')::uuid,
 'Notification test evidence.pdf',12,'application/pdf',
 current_setting('proofport.notify.workspace_a')||'/notify-test/a1.pdf');

do $test$
begin
  if (select count(*) from public.proofport_notifications
      where entity_type='document' and entity_id='notify-test-doc-a1'
        and notification_type='document_uploaded'
        and user_id='97979797-9797-4979-8979-979797979797') <> 1 then
    raise exception 'Workspace member without an override did not receive the activity event';
  end if;
  if exists(select 1 from public.proofport_notifications
      where entity_type='document' and entity_id='notify-test-doc-a1'
        and notification_type='document_uploaded'
        and user_id='96969696-9696-4969-8969-969696969696') then
    raise exception 'Member with in-app preference disabled received a new activity event';
  end if;
end
$test$;

insert into public.proofport_notification_preferences(workspace_id,user_id,in_app_enabled,email_enabled)
values(current_setting('proofport.notify.workspace_a')::uuid,'97979797-9797-4979-8979-979797979797',false,false)
on conflict(workspace_id,user_id) do update set in_app_enabled=false;

update public.documents
set name='Renamed notification test evidence.pdf',
    updated_at=now()+interval '2 minutes'
where id='notify-test-doc-a1';

do $test$
begin
  if (select count(*) from public.proofport_notifications
      where entity_type='document' and entity_id='notify-test-doc-a1'
        and notification_type in ('document_uploaded','document_metadata_updated')) <> 1 then
    raise exception 'Per-user in-app opt-out did not stop later activity notifications';
  end if;
end
$test$;

rollback;


-- ============================================================================
-- 16. rls_isolation.sql
-- ============================================================================
-- Run as a database administrator in the Supabase SQL editor.
-- Synthetic users, metadata and object rows are rolled back at the end.
begin;

insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
  ('55555555-5555-4555-8555-555555555555','authenticated','authenticated','pp-rls-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort RLS A"}'::jsonb,now(),now()),
  ('66666666-6666-4666-8666-666666666666','authenticated','authenticated','pp-rls-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort RLS B"}'::jsonb,now(),now());
update public.workspace_members set role='viewer' where user_id='66666666-6666-4666-8666-666666666666';

select set_config('proofport.test.workspace_a',
  (select workspace_id::text from public.workspace_members where user_id='55555555-5555-4555-8555-555555555555' limit 1),true);
select set_config('proofport.test.workspace_b',
  (select workspace_id::text from public.workspace_members where user_id='66666666-6666-4666-8666-666666666666' limit 1),true);

insert into public.supplier_profiles(id,workspace_id,business_name)
values ('rls-test-a',current_setting('proofport.test.workspace_a')::uuid,'Tenant A');
insert into public.supplier_profiles(id,workspace_id,business_name)
values ('rls-test-b',current_setting('proofport.test.workspace_b')::uuid,'Tenant B');

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path)
values
  ('rls-doc-a',current_setting('proofport.test.workspace_a')::uuid,'a.pdf',1,'application/pdf',current_setting('proofport.test.workspace_a')||'/rls-doc-a/a.pdf'),
  ('rls-doc-b',current_setting('proofport.test.workspace_b')::uuid,'b.pdf',1,'application/pdf',current_setting('proofport.test.workspace_b')||'/rls-doc-b/b.pdf');

insert into public.activity_records(id,workspace_id,record_type,record_date,amount,description,document_id)
values
  ('rls-act-a',current_setting('proofport.test.workspace_a')::uuid,'income',current_date,1,'Tenant A record','rls-doc-a'),
  ('rls-act-b',current_setting('proofport.test.workspace_b')::uuid,'income',current_date,1,'Tenant B record','rls-doc-b');

insert into public.procurement_checklists(id,workspace_id,buyer,opportunity,reviewed_on,source)
values
  ('rls-check-a',current_setting('proofport.test.workspace_a')::uuid,'Buyer A','Tender A',current_date,'test source'),
  ('rls-check-b',current_setting('proofport.test.workspace_b')::uuid,'Buyer B','Tender B',current_date,'test source');

insert into public.procurement_requirements(id,workspace_id,checklist_id,label)
values
  ('rls-req-a',current_setting('proofport.test.workspace_a')::uuid,'rls-check-a','Tenant A requirement'),
  ('rls-req-b',current_setting('proofport.test.workspace_b')::uuid,'rls-check-b','Tenant B requirement');

insert into public.checklist_requirement_documents(workspace_id,requirement_id,document_id)
values
  (current_setting('proofport.test.workspace_a')::uuid,'rls-req-a','rls-doc-a'),
  (current_setting('proofport.test.workspace_b')::uuid,'rls-req-b','rls-doc-b');

insert into storage.objects(id,bucket_id,name,owner,owner_id,metadata)
values
  ('99999999-9999-4999-8999-999999999991','proofport-documents',current_setting('proofport.test.workspace_a')||'/rls-doc-a/a.pdf','55555555-5555-4555-8555-555555555555','55555555-5555-4555-8555-555555555555','{"mimetype":"application/pdf","size":1}'::jsonb),
  ('99999999-9999-4999-8999-999999999992','proofport-documents',current_setting('proofport.test.workspace_b')||'/rls-doc-b/b.pdf','66666666-6666-4666-8666-666666666666','66666666-6666-4666-8666-666666666666','{"mimetype":"application/pdf","size":1}'::jsonb);

set local role authenticated;
select set_config('request.jwt.claim.sub','55555555-5555-4555-8555-555555555555',true);
select set_config('request.jwt.claims','{"sub":"55555555-5555-4555-8555-555555555555","role":"authenticated"}',true);

-- Capture every cross-tenant read from tenant A before switching identity.
select set_config('proofport.test.cross_profiles',(select count(*)::text from public.supplier_profiles where id='rls-test-b'),true);
select set_config('proofport.test.cross_documents',(select count(*)::text from public.documents where id='rls-doc-b'),true);
select set_config('proofport.test.cross_activity',(select count(*)::text from public.activity_records where id='rls-act-b'),true);
select set_config('proofport.test.cross_checklists',(select count(*)::text from public.procurement_checklists where id='rls-check-b'),true);
select set_config('proofport.test.cross_requirements',(select count(*)::text from public.procurement_requirements where id='rls-req-b'),true);
select set_config('proofport.test.cross_mappings',(select count(*)::text from public.checklist_requirement_documents where requirement_id='rls-req-b'),true);
select set_config('proofport.test.cross_storage_objects',(select count(*)::text from storage.objects where name=current_setting('proofport.test.workspace_b')||'/rls-doc-b/b.pdf'),true);

-- Switch to tenant B, whose workspace role is viewer.
select set_config('request.jwt.claim.sub','66666666-6666-4666-8666-666666666666',true);
select set_config('request.jwt.claims','{"sub":"66666666-6666-4666-8666-666666666666","role":"authenticated"}',true);
select set_config('proofport.test.viewer_own_profile_read',(select count(*)::text from public.supplier_profiles where id='rls-test-b'),true);
with changed as (
  update public.supplier_profiles set business_name='FORBIDDEN' where id='rls-test-b' returning id
)
select set_config('proofport.test.viewer_profile_updates',(select count(*)::text from changed),true);
with changed as (
  update public.documents set name='FORBIDDEN.pdf' where id='rls-doc-b' returning id
)
select set_config('proofport.test.viewer_document_updates',(select count(*)::text from changed),true);
select jsonb_build_object(
  'cross_profiles',current_setting('proofport.test.cross_profiles')::int,
  'cross_documents',current_setting('proofport.test.cross_documents')::int,
  'cross_activity_records',current_setting('proofport.test.cross_activity')::int,
  'cross_checklists',current_setting('proofport.test.cross_checklists')::int,
  'cross_requirements',current_setting('proofport.test.cross_requirements')::int,
  'cross_requirement_mappings',current_setting('proofport.test.cross_mappings')::int,
  'cross_storage_objects',current_setting('proofport.test.cross_storage_objects')::int,
  'viewer_own_profile_read',current_setting('proofport.test.viewer_own_profile_read')::int,
  'viewer_profile_updates',current_setting('proofport.test.viewer_profile_updates')::int,
  'viewer_document_updates',current_setting('proofport.test.viewer_document_updates')::int
) as proofport_rls_isolation_results;

rollback;
-- Expected: every cross_* count = 0; viewer_own_profile_read = 1;
-- viewer update counts = 0. Storage delete policy is separately checked in catalog policy metadata.


-- ============================================================================
-- 17. security_storage_policies.sql
-- ============================================================================
-- Catalog and RLS security regression checks for ProofPort.
-- This test is read-only and does not alter Storage objects or commerce tables.
select jsonb_build_object(
  'private_bucket', coalesce((select public = false from storage.buckets where id='proofport-documents'),false),
  'ten_mb_limit', coalesce((select file_size_limit = 10485760 from storage.buckets where id='proofport-documents'),false),
  'allowed_mime_types_limited', coalesce((select cardinality(allowed_mime_types)=6 from storage.buckets where id='proofport-documents'),false),
  'storage_select_policy_scoped_to_member', exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_documents_read_member' and cmd='SELECT'
      and qual like '%workspace_members%'
  ),
  'storage_clean_bucket_direct_client_upload_disabled', not exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_documents_insert_editor' and cmd='INSERT'
  ),
  'storage_delete_policy_owner_admin_only', exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_documents_delete_admin' and cmd='DELETE'
      and qual like '%owner%admin%'
  ),
  'subscription_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_subscriptions'::regclass),
  'payment_attempt_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_payment_attempts'::regclass),
  'webhook_event_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_webhook_events'::regclass),
  'webhook_ledger_explicit_client_deny_policy', exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='proofport_webhook_events'
      and policyname='proofport_webhook_events_deny_clients' and cmd='ALL'
      and qual='false' and with_check='false'
  ),
  'ai_usage_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_ai_usage'::regclass),
  'ai_usage_explicit_client_deny_policy', exists (
    select 1 from pg_policies
    where schemaname='public' and tablename='proofport_ai_usage'
      and policyname='proofport_ai_usage_deny_clients' and cmd='ALL'
      and qual='false' and with_check='false'
  ),
  'authenticated_cannot_read_or_write_ai_usage', not has_table_privilege('authenticated','public.proofport_ai_usage','SELECT')
    and not has_table_privilege('authenticated','public.proofport_ai_usage','INSERT')
    and not has_table_privilege('authenticated','public.proofport_ai_usage','UPDATE')
    and not has_table_privilege('authenticated','public.proofport_ai_usage','DELETE'),
  'only_service_role_can_claim_ai_usage', has_function_privilege('service_role','public.proofport_claim_ai_request(uuid,uuid,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_claim_ai_request(uuid,uuid,integer)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_claim_ai_request(uuid,uuid,integer)','EXECUTE'),
  'authenticated_cannot_write_subscriptions', not has_table_privilege('authenticated','public.proofport_subscriptions','UPDATE')
    and not has_table_privilege('authenticated','public.proofport_subscriptions','INSERT')
    and not has_table_privilege('authenticated','public.proofport_subscriptions','DELETE'),
  'authenticated_cannot_write_payment_attempts', not has_table_privilege('authenticated','public.proofport_payment_attempts','INSERT')
    and not has_table_privilege('authenticated','public.proofport_payment_attempts','UPDATE')
    and not has_table_privilege('authenticated','public.proofport_payment_attempts','DELETE'),
  'authenticated_cannot_read_webhook_payload_ledger', not has_table_privilege('authenticated','public.proofport_webhook_events','SELECT'),
  'only_service_role_can_finalize_payments', has_function_privilege('service_role','public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_finalize_paystack_payment(text,text,text,text,bigint,text,text,text)','EXECUTE'),
  'only_service_role_can_record_webhook_events', has_function_privilege('service_role','public.proofport_record_paystack_webhook_event(text,text,text)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_record_paystack_webhook_event(text,text,text)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_record_paystack_webhook_event(text,text,text)','EXECUTE'),
  'only_service_role_can_mark_webhook_retry', has_function_privilege('service_role','public.proofport_mark_paystack_webhook_retry(text,text,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_mark_paystack_webhook_retry(text,text,integer)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_mark_paystack_webhook_retry(text,text,integer)','EXECUTE'),
  'email_delivery_rls_enabled', (select relrowsecurity from pg_class where oid='public.proofport_notification_deliveries'::regclass),
  'email_delivery_explicit_client_deny_policy', exists (
    select 1 from pg_policies where schemaname='public' and tablename='proofport_notification_deliveries'
      and policyname='proofport_notification_deliveries_deny_clients' and cmd='ALL'
      and qual='false' and with_check='false'
  ),
  'authenticated_cannot_read_or_write_email_queue', not has_table_privilege('authenticated','public.proofport_notification_deliveries','SELECT')
    and not has_table_privilege('authenticated','public.proofport_notification_deliveries','INSERT')
    and not has_table_privilege('authenticated','public.proofport_notification_deliveries','UPDATE')
    and not has_table_privilege('authenticated','public.proofport_notification_deliveries','DELETE'),
  'only_service_role_can_claim_email_queue', has_function_privilege('service_role','public.proofport_claim_notification_email_deliveries(integer,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_claim_notification_email_deliveries(integer,integer)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_claim_notification_email_deliveries(integer,integer)','EXECUTE'),
  'only_service_role_can_mark_email_sent', has_function_privilege('service_role','public.proofport_mark_notification_email_sent(uuid,text)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_mark_notification_email_sent(uuid,text)','EXECUTE'),
  'only_service_role_can_retry_email', has_function_privilege('service_role','public.proofport_mark_notification_email_retry(uuid,text,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_mark_notification_email_retry(uuid,text,integer)','EXECUTE'),
  'only_service_role_can_begin_email_attempt', has_function_privilege('service_role','public.proofport_begin_notification_email_attempt(uuid)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_begin_notification_email_attempt(uuid)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_begin_notification_email_attempt(uuid)','EXECUTE')
) as proofport_security_storage_checks;


-- ============================================================================
-- 18. paystack_webhook_recovery_claim.sql
-- ============================================================================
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


-- ============================================================================
-- 19. proofport_notification_email_queue.sql
-- ============================================================================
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


-- ============================================================================
-- 20. proofport_expiry_alert_preferences.sql
-- ============================================================================
-- ProofPort per-member configurable expiry alert windows.
-- The test creates two synthetic members and three synthetic files in one workspace.
-- All records, notifications and jobs are removed by the final rollback.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('98989898-9898-4989-8989-989898989898','authenticated','authenticated','proofport-alert-owner@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Alert Owner"}'::jsonb,now(),now()),
 ('99999999-9999-4999-8999-999999999999','authenticated','authenticated','proofport-alert-member@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Alert Member"}'::jsonb,now(),now());

select set_config('proofport.alert.workspace',
  (select workspace_id::text from public.workspace_members
   where user_id='98989898-9898-4989-8989-989898989898' and role='owner' limit 1),true);

insert into public.workspace_members(workspace_id,user_id,role)
values(current_setting('proofport.alert.workspace')::uuid,'99999999-9999-4999-8999-999999999999','member');

insert into public.proofport_notification_preferences(workspace_id,user_id,in_app_enabled,email_enabled,expiry_alert_days)
values
 (current_setting('proofport.alert.workspace')::uuid,'98989898-9898-4989-8989-989898989898',true,false,array[14,0]),
 (current_setting('proofport.alert.workspace')::uuid,'99999999-9999-4999-8999-999999999999',true,false,array[30])
on conflict(workspace_id,user_id) do update
set in_app_enabled=excluded.in_app_enabled,email_enabled=excluded.email_enabled,expiry_alert_days=excluded.expiry_alert_days;

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,category,storage_path,expiry_date)
values
 ('alert-window-14',current_setting('proofport.alert.workspace')::uuid,'Fourteen day evidence.pdf',1,'application/pdf','Business registration',current_setting('proofport.alert.workspace')||'/alert-window-14/file.pdf',current_date+14),
 ('alert-window-30',current_setting('proofport.alert.workspace')::uuid,'Thirty day evidence.pdf',1,'application/pdf','Tax clearance',current_setting('proofport.alert.workspace')||'/alert-window-30/file.pdf',current_date+30),
 ('alert-window-0',current_setting('proofport.alert.workspace')::uuid,'Expiry day evidence.pdf',1,'application/pdf','Insurance',current_setting('proofport.alert.workspace')||'/alert-window-0/file.pdf',current_date);

do $$
begin
  if not proofport_private.valid_expiry_alert_days(array[90,30,7,0]) then
    raise exception 'A valid custom alert window list was rejected';
  end if;
  if not proofport_private.valid_expiry_alert_days(array[]::integer[]) then
    raise exception 'An empty alert list should disable all reminders';
  end if;
  if proofport_private.valid_expiry_alert_days(array[14,14]) then
    raise exception 'Duplicate alert windows were accepted';
  end if;
  if proofport_private.valid_expiry_alert_days(array[366]) then
    raise exception 'Alert windows beyond 365 days were accepted';
  end if;
end;
$$;

set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select proofport_private.run_expiry_notification_worker(100) as processed_jobs;
reset role;

do $$
declare
  v_workspace uuid := current_setting('proofport.alert.workspace')::uuid;
  v_owner uuid := '98989898-9898-4989-8989-989898989898';
  v_member uuid := '99999999-9999-4999-8999-999999999999';
begin
  if not exists(select 1 from public.proofport_notifications
    where workspace_id=v_workspace and user_id=v_owner and document_id='alert-window-14'
      and notification_type='expires_in_14_days') then
    raise exception 'Owner did not receive the selected 14-day reminder';
  end if;
  if not exists(select 1 from public.proofport_notifications
    where workspace_id=v_workspace and user_id=v_owner and document_id='alert-window-0'
      and notification_type='expired') then
    raise exception 'Owner did not receive the selected expiry-day alert';
  end if;
  if not exists(select 1 from public.proofport_notifications
    where workspace_id=v_workspace and user_id=v_member and document_id='alert-window-30'
      and notification_type='expires_in_30_days') then
    raise exception 'Member did not receive the selected 30-day reminder';
  end if;
  if exists(select 1 from public.proofport_notifications
    where workspace_id=v_workspace and user_id=v_owner and document_id='alert-window-30'
      and notification_type='expires_in_30_days') then
    raise exception 'Owner received an alert outside their selected windows';
  end if;
  if exists(select 1 from public.proofport_notifications
    where workspace_id=v_workspace and user_id=v_member and document_id='alert-window-14'
      and notification_type='expires_in_14_days') then
    raise exception 'Member received an alert outside their selected windows';
  end if;
end;
$$;

select jsonb_build_object(
  'owner_windows',(select expiry_alert_days from public.proofport_notification_preferences
    where workspace_id=current_setting('proofport.alert.workspace')::uuid and user_id='98989898-9898-4989-8989-989898989898'),
  'member_windows',(select expiry_alert_days from public.proofport_notification_preferences
    where workspace_id=current_setting('proofport.alert.workspace')::uuid and user_id='99999999-9999-4999-8999-999999999999'),
  'owner_14_day_alert',exists(select 1 from public.proofport_notifications where document_id='alert-window-14' and user_id='98989898-9898-4989-8989-989898989898' and notification_type='expires_in_14_days'),
  'owner_expiry_day_alert',exists(select 1 from public.proofport_notifications where document_id='alert-window-0' and user_id='98989898-9898-4989-8989-989898989898' and notification_type='expired'),
  'member_30_day_alert',exists(select 1 from public.proofport_notifications where document_id='alert-window-30' and user_id='99999999-9999-4999-8999-999999999999' and notification_type='expires_in_30_days'),
  'cross_window_alerts',0
) as proofport_expiry_alert_preferences_results;

rollback;

-- ============================================================================
-- 21. proofport_ai_conversations.sql
-- ============================================================================
-- Conversation persistence and tenant/privacy regression.
-- Two synthetic supplier accounts are created; all data is rolled back.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('11111111-1111-4111-8111-111111111111','authenticated','authenticated','proofport-chat-a@example.invalid',now(),
  '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Conversation Owner A"}'::jsonb,now(),now()),
 ('22222222-2222-4222-8222-222222222222','authenticated','authenticated','proofport-chat-b@example.invalid',now(),
  '{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Conversation Owner B"}'::jsonb,now(),now());

select set_config('proofport.chat.workspace_a',
  (select workspace_id::text from public.workspace_members where user_id='11111111-1111-4111-8111-111111111111' and role='owner' limit 1),true);
select set_config('proofport.chat.workspace_b',
  (select workspace_id::text from public.workspace_members where user_id='22222222-2222-4222-8222-222222222222' and role='owner' limit 1),true);

set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
select set_config('request.jwt.claims','{"sub":"11111111-1111-4111-8111-111111111111","role":"authenticated"}',true);

with inserted as (
  insert into public.proofport_ai_conversations(workspace_id,created_by,title)
  values(current_setting('proofport.chat.workspace_a')::uuid,'11111111-1111-4111-8111-111111111111','Laptop procurement draft')
  returning id
)
select set_config('proofport.chat.conversation_id',(select id::text from inserted),true);

insert into public.proofport_ai_messages(conversation_id,workspace_id,user_id,role,content)
values(
  current_setting('proofport.chat.conversation_id')::uuid,
  current_setting('proofport.chat.workspace_a')::uuid,
  '11111111-1111-4111-8111-111111111111',
  'user',
  'Prepare a supplier-authored draft for 10 office laptops.'
);

do $test$
begin
  begin
    insert into public.proofport_ai_messages(conversation_id,workspace_id,user_id,role,content)
    values(
      current_setting('proofport.chat.conversation_id')::uuid,
      current_setting('proofport.chat.workspace_a')::uuid,
      '11111111-1111-4111-8111-111111111111',
      'assistant',
      'A browser user must not be able to forge an assistant reply.'
    );
    raise exception 'Authenticated browser user was able to insert a forged assistant reply';
  exception
    when insufficient_privilege then null;
  end;
end;
$test$;

select set_config('proofport.chat.owner_conversation_count',
  (select count(*)::text from public.proofport_ai_conversations
   where id=current_setting('proofport.chat.conversation_id')::uuid),true);
select set_config('proofport.chat.owner_message_count',
  (select count(*)::text from public.proofport_ai_messages
   where conversation_id=current_setting('proofport.chat.conversation_id')::uuid),true);

select set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
select set_config('request.jwt.claims','{"sub":"22222222-2222-4222-8222-222222222222","role":"authenticated"}',true);

select set_config('proofport.chat.cross_conversation_count',
  (select count(*)::text from public.proofport_ai_conversations
   where id=current_setting('proofport.chat.conversation_id')::uuid),true);
select set_config('proofport.chat.cross_message_count',
  (select count(*)::text from public.proofport_ai_messages
   where conversation_id=current_setting('proofport.chat.conversation_id')::uuid),true);

reset role;

do $test$
begin
  if current_setting('proofport.chat.owner_conversation_count')::integer <> 1 then
    raise exception 'Conversation owner could not read their saved conversation';
  end if;
  if current_setting('proofport.chat.owner_message_count')::integer <> 1 then
    raise exception 'Conversation owner could not read their saved user message';
  end if;
  if current_setting('proofport.chat.cross_conversation_count')::integer <> 0 then
    raise exception 'A different workspace user could read a private conversation';
  end if;
  if current_setting('proofport.chat.cross_message_count')::integer <> 0 then
    raise exception 'A different workspace user could read private conversation messages';
  end if;
end;
$test$;

select jsonb_build_object(
  'owner_can_read_conversation',current_setting('proofport.chat.owner_conversation_count')::integer=1,
  'owner_can_read_message',current_setting('proofport.chat.owner_message_count')::integer=1,
  'cross_user_conversation_reads',current_setting('proofport.chat.cross_conversation_count')::integer,
  'cross_user_message_reads',current_setting('proofport.chat.cross_message_count')::integer,
  'browser_assistant_message_forgery_blocked',true
) as proofport_ai_conversation_results;

rollback;

-- ============================================================================
-- 22. proofport_ai_fk_covering_indexes.sql
-- ============================================================================
-- Read-only assertions for the composite foreign-key indexes added for AI
-- conversation messages and per-member notification delivery rows.
-- Read-only assertions for composite foreign-key covering indexes.

do $proofport_ai_fk_index_test$
declare
  missing_indexes text[];
begin
  select array_agg(expected.index_name order by expected.index_name)
    into missing_indexes
  from (values
    ('proofport_ai_messages', 'proofport_ai_messages_conversation_workspace_idx', 'conversation_id, workspace_id'),
    ('proofport_ai_messages', 'proofport_ai_messages_workspace_user_idx', 'workspace_id, user_id'),
    ('proofport_notification_deliveries', 'proofport_notification_deliveries_workspace_user_idx', 'workspace_id, user_id')
  ) as expected(table_name, index_name, column_list)
  where not exists (
    select 1
    from pg_indexes actual
    where actual.schemaname = 'public'
      and actual.tablename = expected.table_name
      and actual.indexname = expected.index_name
      and position(expected.column_list in replace(actual.indexdef, '"', '')) > 0
  );

  if coalesce(cardinality(missing_indexes), 0) > 0 then
    raise exception 'Missing or incorrectly ordered ProofPort FK indexes: %', array_to_string(missing_indexes, ', ');
  end if;
end;
$proofport_ai_fk_index_test$;

select jsonb_build_object(
  'ai_messages_conversation_workspace_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_ai_messages'
      and indexname='proofport_ai_messages_conversation_workspace_idx'
      and position('(conversation_id, workspace_id)' in replace(indexdef, '"', '')) > 0
  ),
  'ai_messages_workspace_user_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_ai_messages'
      and indexname='proofport_ai_messages_workspace_user_idx'
      and position('(workspace_id, user_id)' in replace(indexdef, '"', '')) > 0
  ),
  'notification_deliveries_workspace_user_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_notification_deliveries'
      and indexname='proofport_notification_deliveries_workspace_user_idx'
      and position('(workspace_id, user_id)' in replace(indexdef, '"', '')) > 0
  )
) as proofport_ai_fk_covering_index_results;

-- Security and privacy catalog assertions.
-- Read-only catalog assertions for the ProofPort security/privacy migration.
select jsonb_build_object(
  'quarantine_bucket_private', coalesce((select public = false from storage.buckets where id='proofport-quarantine'),false),
  'clean_bucket_direct_client_upload_disabled', not exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_documents_insert_editor' and cmd='INSERT'
  ),
  'quarantine_bucket_ten_mb', coalesce((select file_size_limit=10485760 from storage.buckets where id='proofport-quarantine'),false),
  'scan_ledger_rls_enabled', coalesce((select relrowsecurity from pg_class where oid='public.proofport_document_scans'::regclass),false),
  'scan_ledger_client_read_denied', not has_table_privilege('authenticated','public.proofport_document_scans','SELECT'),
  'scan_ledger_service_role_insert', has_table_privilege('service_role','public.proofport_document_scans','INSERT'),
  'ai_reserve_rpc_service_only', has_function_privilege('service_role','public.proofport_reserve_ai_request(uuid,uuid,integer,integer)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_reserve_ai_request(uuid,uuid,integer,integer)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_reserve_ai_request(uuid,uuid,integer,integer)','EXECUTE'),
  'ai_settle_rpc_service_only', has_function_privilege('service_role','public.proofport_settle_ai_request(uuid,boolean,text,text,text)','EXECUTE')
    and not has_function_privilege('authenticated','public.proofport_settle_ai_request(uuid,boolean,text,text,text)','EXECUTE')
    and not has_function_privilege('anon','public.proofport_settle_ai_request(uuid,boolean,text,text,text)','EXECUTE'),
  'quarantine_upload_member_policy', exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname='proofport_quarantine_insert_member' and cmd='INSERT'
      and with_check like '%workspace_members%'
  ),
  'quarantine_no_client_read_policy', not exists (
    select 1 from pg_policies where schemaname='storage' and tablename='objects'
      and policyname ilike '%quarantine%' and cmd='SELECT'
  ),
  'retention_policy_rls', coalesce((select relrowsecurity from pg_class where oid='public.proofport_retention_policies'::regclass),false),
  'retention_run_rls', coalesce((select relrowsecurity from pg_class where oid='public.proofport_retention_runs'::regclass),false),
  'authenticated_cannot_read_retention_runs', not has_table_privilege('authenticated','public.proofport_retention_runs','SELECT'),
  'create_workspace_public_wrapper_is_invoker', coalesce((select not prosecdef from pg_proc where oid='public.proofport_create_workspace(text)'::regprocedure),false),
  'requirement_review_public_wrapper_is_invoker', coalesce((select not prosecdef from pg_proc where oid='public.proofport_set_requirement_review(uuid,text,text,text)'::regprocedure),false),
  'create_workspace_private_helper_is_definer', coalesce((select prosecdef from pg_proc where oid='proofport_rpc.proofport_create_workspace_impl(text)'::regprocedure),false),
  'requirement_review_private_helper_is_definer', coalesce((select prosecdef from pg_proc where oid='proofport_rpc.proofport_set_requirement_review_impl(uuid,text,text,text)'::regprocedure),false),
  'create_workspace_anon_denied', not has_function_privilege('anon','public.proofport_create_workspace(text)','EXECUTE'),
  'requirement_review_anon_denied', not has_function_privilege('anon','public.proofport_set_requirement_review(uuid,text,text,text)','EXECUTE'),
  'payment_creator_anonymized_on_delete', exists (
    select 1 from pg_constraint where conname='proofport_payment_attempts_created_by_fkey'
      and pg_get_constraintdef(oid) ilike '%ON DELETE SET NULL%'
  ),
  'passport_issuer_anonymized_on_delete', exists (
    select 1 from pg_constraint where conname='proofport_vendor_passports_created_by_fkey'
      and pg_get_constraintdef(oid) ilike '%ON DELETE SET NULL%'
  ),
  'review_actor_anonymized_on_delete', exists (
    select 1 from pg_constraint where conname='proofport_requirement_review_events_actor_id_fkey'
      and pg_get_constraintdef(oid) ilike '%ON DELETE SET NULL%'
  )
) as proofport_security_privacy_catalog_results;

-- New rollback-only regression suites for the revised usage meter and
-- account-level workspace-creation limits.
\ir proofport_ai_usage_reservations.sql
\ir proofport_workspace_creation_limits.sql
