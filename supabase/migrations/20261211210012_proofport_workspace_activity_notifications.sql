-- ProofPort workspace activity notifications and per-user preferences.
-- Existing expiry reminders and notification rows are preserved.
begin;

alter table public.proofport_notifications
  alter column document_id drop not null,
  alter column expiry_date drop not null,
  add column if not exists entity_type text,
  add column if not exists entity_id text,
  add column if not exists metadata jsonb not null default '{}'::jsonb,
  add column if not exists event_key text;

alter table public.proofport_notifications
  drop constraint if exists proofport_notifications_notification_type_check;
alter table public.proofport_notifications
  add constraint proofport_notifications_notification_type_check
  check (notification_type = any (array[
    'expires_in_30_days','expires_in_7_days','expired',
    'document_uploaded','document_replaced','document_metadata_updated',
    'business_profile_created','profile_updated',
    'checklist_created','checklist_updated',
    'requirement_added','requirement_updated','evidence_mapped',
    'requirement_reviewed','subscription_changed'
  ]::text[]));

create unique index if not exists proofport_notifications_event_key
  on public.proofport_notifications(workspace_id,user_id,event_key)
  where event_key is not null;

create table if not exists public.proofport_notification_preferences (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  in_app_enabled boolean not null default true,
  email_enabled boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key(workspace_id,user_id),
  constraint proofport_notification_preferences_member_fk
    foreign key(workspace_id,user_id) references public.workspace_members(workspace_id,user_id) on delete cascade
);

alter table public.proofport_notification_preferences enable row level security;
drop policy if exists proofport_notification_preferences_read_self on public.proofport_notification_preferences;
create policy proofport_notification_preferences_read_self
  on public.proofport_notification_preferences for select to authenticated
  using (user_id=(select auth.uid())
    and exists(select 1 from public.workspace_members wm
      where wm.workspace_id=proofport_notification_preferences.workspace_id
        and wm.user_id=(select auth.uid())));
drop policy if exists proofport_notification_preferences_insert_self on public.proofport_notification_preferences;
create policy proofport_notification_preferences_insert_self
  on public.proofport_notification_preferences for insert to authenticated
  with check (user_id=(select auth.uid())
    and exists(select 1 from public.workspace_members wm
      where wm.workspace_id=proofport_notification_preferences.workspace_id
        and wm.user_id=(select auth.uid())));
drop policy if exists proofport_notification_preferences_update_self on public.proofport_notification_preferences;
create policy proofport_notification_preferences_update_self
  on public.proofport_notification_preferences for update to authenticated
  using (user_id=(select auth.uid())
    and exists(select 1 from public.workspace_members wm
      where wm.workspace_id=proofport_notification_preferences.workspace_id
        and wm.user_id=(select auth.uid())))
  with check (user_id=(select auth.uid())
    and exists(select 1 from public.workspace_members wm
      where wm.workspace_id=proofport_notification_preferences.workspace_id
        and wm.user_id=(select auth.uid())));

revoke all on public.proofport_notification_preferences from anon;
grant select,insert,update on public.proofport_notification_preferences to authenticated;

create or replace function proofport_private.notify_workspace_activity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_new jsonb := to_jsonb(new);
  v_old jsonb := case when tg_op='UPDATE' then to_jsonb(old) else '{}'::jsonb end;
  v_workspace_id uuid;
  v_entity_type text;
  v_entity_id text;
  v_event_type text;
  v_title text;
  v_message text;
  v_event_key text;
  v_metadata jsonb := '{}'::jsonb;
  v_document_id text;
  v_now_text text;
begin
  v_workspace_id := nullif(v_new->>'workspace_id','')::uuid;
  if v_workspace_id is null then return new; end if;

  v_entity_id := coalesce(v_new->>'id',
    concat_ws(':',nullif(v_new->>'requirement_id',''),nullif(v_new->>'document_id','')));
  v_now_text := coalesce(v_new->>'updated_at',v_new->>'created_at',clock_timestamp()::text);

  if tg_table_name='documents' then
    v_entity_type := 'document';
    v_document_id := v_new->>'id';
    if tg_op='INSERT' then
      v_event_type := 'document_uploaded';
      v_title := 'New evidence uploaded';
      v_message := coalesce(v_new->>'name','A document') || ' was added to the workspace evidence vault.';
    elsif v_new->>'storage_path' is distinct from v_old->>'storage_path' then
      v_event_type := 'document_replaced';
      v_title := 'Evidence document replaced';
      v_message := coalesce(v_new->>'name','A document') || ' has a new current file version.';
    elsif (v_new->>'name',v_new->>'category',v_new->>'issuer',v_new->>'issue_date',v_new->>'expiry_date',v_new->>'note')
       is distinct from
       (v_old->>'name',v_old->>'category',v_old->>'issuer',v_old->>'issue_date',v_old->>'expiry_date',v_old->>'note') then
      v_event_type := 'document_metadata_updated';
      v_title := 'Evidence details updated';
      v_message := coalesce(v_new->>'name','A document') || ' metadata or validity dates were updated.';
    else
      return new;
    end if;
    v_metadata := jsonb_build_object('document_name',v_new->>'name','category',v_new->>'category');
  elsif tg_table_name='supplier_profiles' then
    v_entity_type := 'business_profile';
    if tg_op='INSERT' then
      v_event_type := 'business_profile_created';
      v_title := 'Business profile created';
      v_message := 'The supplier business profile was created.';
    elsif (v_new->>'business_name',v_new->>'legal_name',v_new->>'registration_ref',v_new->>'sector',v_new->>'country',v_new->>'contact_email',v_new->>'telephone',v_new->>'website')
       is distinct from
       (v_old->>'business_name',v_old->>'legal_name',v_old->>'registration_ref',v_old->>'sector',v_old->>'country',v_old->>'contact_email',v_old->>'telephone',v_old->>'website') then
      v_event_type := 'profile_updated';
      v_title := 'Business profile updated';
      v_message := 'The supplier business profile details were updated.';
    else
      return new;
    end if;
  elsif tg_table_name='procurement_checklists' then
    v_entity_type := 'checklist';
    if tg_op='INSERT' then
      v_event_type := 'checklist_created';
      v_title := 'Buyer checklist created';
      v_message := coalesce(v_new->>'buyer','A buyer') || ' checklist was added for ' || coalesce(v_new->>'opportunity','a procurement opportunity') || '.';
    elsif (v_new->>'buyer',v_new->>'opportunity',v_new->>'deadline',v_new->>'status',v_new->>'description')
       is distinct from
       (v_old->>'buyer',v_old->>'opportunity',v_old->>'deadline',v_old->>'status',v_old->>'description') then
      v_event_type := 'checklist_updated';
      v_title := 'Buyer checklist updated';
      v_message := coalesce(v_new->>'buyer','A buyer') || ' checklist details or status were updated.';
    else
      return new;
    end if;
    v_metadata := jsonb_build_object('buyer',v_new->>'buyer','opportunity',v_new->>'opportunity');
  elsif tg_table_name='procurement_requirements' then
    v_entity_type := 'requirement';
    if tg_op='INSERT' then
      v_event_type := 'requirement_added';
      v_title := 'Buyer requirement added';
      v_message := coalesce(v_new->>'label','A requirement') || ' was added to a buyer checklist.';
    elsif (v_new->>'label',v_new->>'is_mandatory',v_new->>'validity_rule',v_new->>'additional_conditions')
       is distinct from
       (v_old->>'label',v_old->>'is_mandatory',v_old->>'validity_rule',v_old->>'additional_conditions') then
      v_event_type := 'requirement_updated';
      v_title := 'Buyer requirement updated';
      v_message := coalesce(v_new->>'label','A checklist requirement') || ' was updated.';
    else
      return new;
    end if;
  elsif tg_table_name='checklist_requirement_documents' then
    v_entity_type := 'requirement';
    v_event_type := 'evidence_mapped';
    v_title := 'Evidence linked to a requirement';
    v_message := 'A document was linked to a buyer checklist requirement.';
  elsif tg_table_name='proofport_requirement_review_events' then
    v_entity_type := 'requirement';
    v_event_type := 'requirement_reviewed';
    v_title := 'Requirement review recorded';
    v_message := 'A human review decision was recorded for a buyer checklist requirement.';
    v_metadata := jsonb_build_object('status',v_new->>'status');
  elsif tg_table_name='proofport_subscriptions' then
    v_entity_type := 'subscription';
    if tg_op='INSERT' or (v_new->>'plan_key',v_new->>'status',v_new->>'current_period_end')
       is distinct from
       (v_old->>'plan_key',v_old->>'status',v_old->>'current_period_end') then
      v_event_type := 'subscription_changed';
      v_title := 'Subscription information changed';
      v_message := 'The workspace subscription status or plan information changed.';
    else
      return new;
    end if;
  else
    return new;
  end if;

  v_event_key := v_entity_type || ':' || coalesce(v_entity_id,'unknown') || ':' ||
    v_event_type || ':' || v_now_text;
  insert into public.proofport_notifications(
    workspace_id,user_id,document_id,notification_type,expiry_date,title,message,
    entity_type,entity_id,metadata,event_key
  )
  select v_workspace_id,wm.user_id,v_document_id,v_event_type,null,v_title,v_message,
    v_entity_type,v_entity_id,v_metadata,v_event_key
  from public.workspace_members wm
  left join public.proofport_notification_preferences pref
    on pref.workspace_id=wm.workspace_id and pref.user_id=wm.user_id
  where wm.workspace_id=v_workspace_id
    and coalesce(pref.in_app_enabled,true)
  on conflict (workspace_id,user_id,event_key) where event_key is not null do nothing;

  return new;
end;
$$;

revoke all on function proofport_private.notify_workspace_activity() from public,anon,authenticated;

drop trigger if exists proofport_document_activity on public.documents;
create trigger proofport_document_activity after insert or update on public.documents
for each row execute function proofport_private.notify_workspace_activity();
drop trigger if exists proofport_profile_activity on public.supplier_profiles;
create trigger proofport_profile_activity after insert or update on public.supplier_profiles
for each row execute function proofport_private.notify_workspace_activity();
drop trigger if exists proofport_checklist_activity on public.procurement_checklists;
create trigger proofport_checklist_activity after insert or update on public.procurement_checklists
for each row execute function proofport_private.notify_workspace_activity();
drop trigger if exists proofport_requirement_activity on public.procurement_requirements;
create trigger proofport_requirement_activity after insert or update on public.procurement_requirements
for each row execute function proofport_private.notify_workspace_activity();
drop trigger if exists proofport_requirement_mapping_activity on public.checklist_requirement_documents;
create trigger proofport_requirement_mapping_activity after insert on public.checklist_requirement_documents
for each row execute function proofport_private.notify_workspace_activity();
drop trigger if exists proofport_requirement_review_activity on public.proofport_requirement_review_events;
create trigger proofport_requirement_review_activity after insert on public.proofport_requirement_review_events
for each row execute function proofport_private.notify_workspace_activity();
drop trigger if exists proofport_subscription_activity on public.proofport_subscriptions;
create trigger proofport_subscription_activity after insert or update on public.proofport_subscriptions
for each row execute function proofport_private.notify_workspace_activity();

create or replace function proofport_private.run_expiry_notification_worker(p_limit integer default 100)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_job record;
  v_processed integer := 0;
begin
  insert into public.proofport_notification_jobs(
    job_key,workspace_id,document_id,notification_type,expiry_date,scheduled_for
  )
  select
    d.workspace_id::text || ':' || d.id || ':' || target.notification_type || ':' || d.expiry_date::text,
    d.workspace_id,d.id,target.notification_type,d.expiry_date,
    (d.expiry_date-target.days_before)::date
  from public.documents d
  cross join (values
    (30,'expires_in_30_days'),
    (7,'expires_in_7_days'),
    (0,'expired')
  ) as target(days_before,notification_type)
  where d.expiry_date is not null
    and (d.expiry_date-target.days_before)::date <= current_date
    and (d.expiry_date-target.days_before)::date > current_date-7
  on conflict(job_key) do nothing;

  for v_job in
    select j.* from public.proofport_notification_jobs j
    where j.status='queued' and j.next_attempt_at<=now()
    order by j.scheduled_for,j.created_at
    for update skip locked
    limit greatest(1,least(coalesce(p_limit,100),500))
  loop
    begin
      if not exists(
        select 1 from public.documents d
        where d.id=v_job.document_id and d.workspace_id=v_job.workspace_id
          and d.expiry_date=v_job.expiry_date
      ) then
        update public.proofport_notification_jobs
        set status='processed',processed_at=now(),last_error=null
        where id=v_job.id;
      else
        insert into public.proofport_notifications(
          workspace_id,user_id,document_id,notification_type,expiry_date,title,message
        )
        select v_job.workspace_id,wm.user_id,v_job.document_id,v_job.notification_type,v_job.expiry_date,
          case v_job.notification_type
            when 'expired' then 'Supplier document has expired'
            when 'expires_in_7_days' then 'Supplier document expires in 7 days'
            else 'Supplier document renewal due in 30 days'
          end,
          d.name || case v_job.notification_type
            when 'expired' then ' expired on ' || to_char(v_job.expiry_date,'DD Mon YYYY') || '. Review and replace the file if needed.'
            when 'expires_in_7_days' then ' expires on ' || to_char(v_job.expiry_date,'DD Mon YYYY') || '. Renewal is due soon.'
            else ' expires on ' || to_char(v_job.expiry_date,'DD Mon YYYY') || '. Plan the renewal and update the evidence vault.'
          end
        from public.workspace_members wm
        join public.documents d on d.workspace_id=wm.workspace_id and d.id=v_job.document_id
        left join public.proofport_notification_preferences pref
          on pref.workspace_id=wm.workspace_id and pref.user_id=wm.user_id
        where wm.workspace_id=v_job.workspace_id and d.expiry_date=v_job.expiry_date
          and coalesce(pref.in_app_enabled,true)
        on conflict(workspace_id,user_id,document_id,notification_type,expiry_date) do nothing;

        update public.proofport_notification_jobs
        set status='processed',processed_at=now(),attempt_count=attempt_count+1,last_error=null
        where id=v_job.id;
      end if;
      v_processed:=v_processed+1;
    exception when others then
      update public.proofport_notification_jobs
      set attempt_count=attempt_count+1,
          status=case when attempt_count+1>=5 then 'failed' else 'queued' end,
          next_attempt_at=now()+make_interval(mins=>(5*power(2,least(attempt_count,7)))::integer),
          last_error=left(sqlerrm,500)
      where id=v_job.id;
    end;
  end loop;
  return v_processed;
end;
$function$;

commit;
