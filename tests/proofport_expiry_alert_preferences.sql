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
