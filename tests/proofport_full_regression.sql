-- PROOFPORT DATABASE ACCEPTANCE SUITE
-- Target ONLY ProofPort Supabase project cszkhqmdfvhvyxfqpcyv.
-- Run as a database operator with permission to switch to service_role for test assertions.
-- Data-mutating scripts have their own BEGIN/ROLLBACK transaction and synthetic fixtures.
-- Other scripts are read-only schema, privilege, index, RLS and policy assertions.
-- Do not remove or change ROLLBACK statements. No Commerce/Aivanta data is intentionally referenced.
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
-- ============================================================================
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
 'webhook_attempt_count_expected',1
) as proofport_payment_finalizer_results;
rollback;


-- ============================================================================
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
