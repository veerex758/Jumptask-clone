-- Run in the Supabase SQL editor as a database administrator.
-- Synthetic users and all inserted rows are rolled back.
begin;
insert into auth.users (id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
  ('55555555-5555-4555-8555-555555555555','authenticated','authenticated','pp-rls-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort RLS A"}'::jsonb,now(),now()),
  ('66666666-6666-4666-8666-666666666666','authenticated','authenticated','pp-rls-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"ProofPort RLS B"}'::jsonb,now(),now());
update public.workspace_members set role='viewer' where user_id='66666666-6666-4666-8666-666666666666';
insert into public.supplier_profiles(id,workspace_id,business_name)
select 'rls-test-a',workspace_id,'Tenant A' from public.workspace_members where user_id='55555555-5555-4555-8555-555555555555';
insert into public.supplier_profiles(id,workspace_id,business_name)
select 'rls-test-b',workspace_id,'Tenant B' from public.workspace_members where user_id='66666666-6666-4666-8666-666666666666';
insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path)
select 'rls-doc-a',workspace_id,'a.pdf',1,'application/pdf',workspace_id::text||'/rls-doc-a/a.pdf' from public.workspace_members where user_id='55555555-5555-4555-8555-555555555555';
insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path)
select 'rls-doc-b',workspace_id,'b.pdf',1,'application/pdf',workspace_id::text||'/rls-doc-b/b.pdf' from public.workspace_members where user_id='66666666-6666-4666-8666-666666666666';
insert into public.activity_records(id,workspace_id,record_type,record_date,amount,description,document_id)
select 'rls-act-a',workspace_id,'income',current_date,1,'Tenant A record','rls-doc-a' from public.workspace_members where user_id='55555555-5555-4555-8555-555555555555';
insert into public.activity_records(id,workspace_id,record_type,record_date,amount,description,document_id)
select 'rls-act-b',workspace_id,'income',current_date,1,'Tenant B record','rls-doc-b' from public.workspace_members where user_id='66666666-6666-4666-8666-666666666666';
insert into public.procurement_checklists(id,workspace_id,buyer,opportunity,reviewed_on,source)
select 'rls-check-a',workspace_id,'Buyer A','Tender A',current_date,'test source' from public.workspace_members where user_id='55555555-5555-4555-8555-555555555555';
insert into public.procurement_checklists(id,workspace_id,buyer,opportunity,reviewed_on,source)
select 'rls-check-b',workspace_id,'Buyer B','Tender B',current_date,'test source' from public.workspace_members where user_id='66666666-6666-4666-8666-666666666666';
insert into public.procurement_requirements(id,workspace_id,checklist_id,label)
select 'rls-req-a',workspace_id,'rls-check-a','Tenant A requirement' from public.workspace_members where user_id='55555555-5555-4555-8555-555555555555';
insert into public.procurement_requirements(id,workspace_id,checklist_id,label)
select 'rls-req-b',workspace_id,'rls-check-b','Tenant B requirement' from public.workspace_members where user_id='66666666-6666-4666-8666-666666666666';
insert into public.checklist_requirement_documents(workspace_id,requirement_id,document_id)
select workspace_id,'rls-req-a','rls-doc-a' from public.workspace_members where user_id='55555555-5555-4555-8555-555555555555';
insert into public.checklist_requirement_documents(workspace_id,requirement_id,document_id)
select workspace_id,'rls-req-b','rls-doc-b' from public.workspace_members where user_id='66666666-6666-4666-8666-666666666666';
set local role authenticated;
select set_config('request.jwt.claim.sub','55555555-5555-4555-8555-555555555555',true);
select set_config('request.jwt.claims','{"sub":"55555555-5555-4555-8555-555555555555","role":"authenticated"}',true);
select
  (select count(*) from public.supplier_profiles where id='rls-test-b') as cross_supplier_profiles,
  (select count(*) from public.documents where id='rls-doc-b') as cross_documents,
  (select count(*) from public.activity_records where id='rls-act-b') as cross_activity_records,
  (select count(*) from public.procurement_checklists where id='rls-check-b') as cross_checklists,
  (select count(*) from public.procurement_requirements where id='rls-req-b') as cross_requirements,
  (select count(*) from public.checklist_requirement_documents where requirement_id='rls-req-b') as cross_mappings;
select set_config('request.jwt.claim.sub','66666666-6666-4666-8666-666666666666',true);
select set_config('request.jwt.claims','{"sub":"66666666-6666-4666-8666-666666666666","role":"authenticated"}',true);
with changed as (
  update public.supplier_profiles set business_name='FORBIDDEN' where id='rls-test-b' returning id
)
select
  (select count(*) from public.supplier_profiles where id='rls-test-b') as viewer_can_read_own_profile,
  (select count(*) from changed) as viewer_successful_updates;
rollback;
-- Expected: every cross_* count = 0; viewer_can_read_own_profile = 1; viewer_successful_updates = 0.