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
