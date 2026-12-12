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
