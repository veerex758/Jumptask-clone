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
