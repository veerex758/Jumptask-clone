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

do $$
begin
  if (select version_number from public.documents where id='life-a-doc') <> 2 then
    raise exception 'Document version number did not increment to 2';
  end if;
  if (select count(*) from public.proofport_document_versions where document_id='life-a-doc') <> 2 then
    raise exception 'Document version history should contain v1 and v2';
  end if;
end $$;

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

do $
begin
  if has_column_privilege('authenticated','public.proofport_vendor_passports','snapshot','UPDATE') then
    raise exception 'Authenticated users unexpectedly have UPDATE permission on passport snapshots';
  end if;
  if current_setting('proofport.life.cross_notifications')::int <> 0 then
    raise exception 'Tenant B can read tenant A notifications';
  end if;
  if current_setting('proofport.life.cross_passports')::int <> 0 then
    raise exception 'Tenant A can read tenant B passports';
  end if;
  if current_setting('proofport.life.cross_versions')::int <> 0 then
    raise exception 'Tenant A can read tenant B document versions';
  end if;
  if current_setting('proofport.life.jobs_select_granted')::boolean then
    raise exception 'Authenticated role unexpectedly has notification job table SELECT';
  end if;
  if not exists (
    select 1 from public.proofport_notifications
    where workspace_id=current_setting('proofport.life.workspace_a')::uuid
      and user_id='71717171-7171-4717-8717-717171717171'
      and document_id='life-a-doc'
      and notification_type='expires_in_7_days'
  ) then
    raise exception 'Expiry worker did not create the expected in-app notification';
  end if;
end $$;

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
