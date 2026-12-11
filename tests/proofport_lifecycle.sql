-- ProofPort lifecycle integration test.
-- Uses synthetic accounts and rolls the entire transaction back.
-- Run as a database administrator in the Supabase SQL editor.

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

-- Initial document insert is version 1. Path replacement creates version 2.
select set_config('request.jwt.claim.sub','71717171-7171-4717-8717-717171717171',true);
select set_config('request.jwt.claims','{"sub":"71717171-7171-4717-8717-717171717171","role":"authenticated"}',true);
set local role authenticated;
update public.documents
set storage_path=workspace_id::text||'/'||id||'/versions/v2.pdf', size_bytes=2
where id='life-a-doc';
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

-- Issue a passport as workspace A owner, then permanently revoke it.
set local role authenticated;
insert into public.proofport_vendor_passports(workspace_id,created_by,snapshot)
values (current_setting('proofport.life.workspace_a')::uuid,'71717171-7171-4717-8717-717171717171','{"business":{"name":"Lifecycle A"}}')
returning id gset
\gset
update public.proofport_vendor_passports
set status='revoked', revoked_at=now(), revoked_by='71717171-7171-4717-8717-717171717171', revoke_reason='Lifecycle SQL test'
where id=:'id';
reset role;

do $$
begin
  if (select status from public.proofport_vendor_passports where id=:'id') <> 'revoked' then
    raise exception 'Vendor Passport was not revoked';
  end if;
end $$;

-- Tenant A must not see tenant B passport rows or version history.
reset role;
insert into public.proofport_vendor_passports(workspace_id,created_by,snapshot)
values (current_setting('proofport.life.workspace_b')::uuid,'72727272-7272-4727-8727-727272727272','{"business":{"name":"Lifecycle B"}}');

set local role authenticated;
select set_config('request.jwt.claim.sub','71717171-7171-4717-8717-717171717171',true);
select set_config('request.jwt.claims','{"sub":"71717171-7171-4717-8717-717171717171","role":"authenticated"}',true);
select set_config('proofport.life.cross_passports',
  (select count(*)::text from public.proofport_vendor_passports where workspace_id=current_setting('proofport.life.workspace_b')::uuid),true);
select set_config('proofport.life.cross_versions',
  (select count(*)::text from public.proofport_document_versions where document_id='life-b-doc'),true);
select set_config('proofport.life.jobs_visible',
  (select count(*)::text from public.proofport_notification_jobs),true);
reset role;

-- Service role can run the worker. It creates a seven-day in-app notification
-- for tenant A's three-day-to-expiry document. No email/WhatsApp is sent.
set local role service_role;
select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select proofport_private.run_expiry_notification_worker(100) as processed_jobs;
reset role;

do $$
declare
  passport_id uuid;
begin
  select id into passport_id from public.proofport_vendor_passports
  where passport_number like 'PP-%' and workspace_id=current_setting('proofport.life.workspace_a')::uuid
  order by issued_at desc limit 1;
  if current_setting('proofport.life.cross_passports')::int <> 0 then
    raise exception 'Tenant A can read tenant B passports';
  end if;
  if current_setting('proofport.life.cross_versions')::int <> 0 then
    raise exception 'Tenant A can read tenant B document versions';
  end if;
  if current_setting('proofport.life.jobs_visible')::int <> 0 then
    raise exception 'Authenticated user can read the notification job ledger';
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
 'passport_revoked',(select status='revoked' from public.proofport_vendor_passports where workspace_id=current_setting('proofport.life.workspace_a')::uuid order by issued_at desc limit 1),
 'tenant_b_passports_visible_to_a',current_setting('proofport.life.cross_passports')::int,
 'tenant_b_versions_visible_to_a',current_setting('proofport.life.cross_versions')::int,
 'notification_jobs_visible_to_authenticated',current_setting('proofport.life.jobs_visible')::int,
 'expiry_notification_created',exists(select 1 from public.proofport_notifications where workspace_id=current_setting('proofport.life.workspace_a')::uuid and document_id='life-a-doc' and notification_type='expires_in_7_days')
) as proofport_lifecycle_test_results;

rollback;
