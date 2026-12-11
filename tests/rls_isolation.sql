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
with changed as (
  delete from storage.objects where name=current_setting('proofport.test.workspace_b')||'/rls-doc-b/b.pdf' returning id
)
select set_config('proofport.test.viewer_storage_deletes',(select count(*)::text from changed),true);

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
  'viewer_document_updates',current_setting('proofport.test.viewer_document_updates')::int,
  'viewer_storage_deletes',current_setting('proofport.test.viewer_storage_deletes')::int
) as proofport_rls_isolation_results;

rollback;
-- Expected: every cross_* and viewer_*_updates/deletes count = 0;
-- viewer_own_profile_read = 1.
