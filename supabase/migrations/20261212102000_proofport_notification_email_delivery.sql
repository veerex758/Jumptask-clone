-- ProofPort opt-in email delivery queue with leases, bounded retries and safe replay.
-- Does not send email, modify external provider settings or activate a scheduler.
begin;

alter table public.proofport_notifications
  add column if not exists in_app_enabled boolean not null default true;

create table if not exists public.proofport_notification_deliveries (
  id uuid primary key default gen_random_uuid(),
  notification_id uuid not null references public.proofport_notifications(id) on delete cascade,
  workspace_id uuid not null,
  user_id uuid not null,
  status text not null default 'queued'
    check (status in ('queued','processing','sent','failed','suppressed')),
  attempt_count integer not null default 0 check (attempt_count between 0 and 8),
  max_attempts integer not null default 8 check (max_attempts between 1 and 8),
  manual_replay_count integer not null default 0 check (manual_replay_count between 0 and 3),
  next_attempt_at timestamptz not null default now(),
  processing_started_at timestamptz,
  processing_lease_until timestamptz,
  provider_message_id text,
  last_error text,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint proofport_notification_deliveries_member_fk
    foreign key (workspace_id,user_id)
    references public.workspace_members(workspace_id,user_id) on delete cascade,
  constraint proofport_notification_deliveries_unique
    unique (notification_id,user_id)
);

create index if not exists proofport_notification_deliveries_due_idx
  on public.proofport_notification_deliveries(status,next_attempt_at,processing_lease_until,created_at)
  where status in ('queued','processing');

alter table public.proofport_notification_deliveries enable row level security;
drop policy if exists proofport_notification_deliveries_deny_clients on public.proofport_notification_deliveries;
create policy proofport_notification_deliveries_deny_clients
  on public.proofport_notification_deliveries for all to authenticated
  using (false) with check (false);
revoke all on public.proofport_notification_deliveries from public,anon,authenticated;
grant all on public.proofport_notification_deliveries to service_role;

create or replace function proofport_private.queue_notification_email(
  p_notification_id uuid,
  p_workspace_id uuid,
  p_user_id uuid
)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.proofport_notification_deliveries(notification_id,workspace_id,user_id)
  select p_notification_id,p_workspace_id,p_user_id
  where exists (
    select 1 from public.proofport_notification_preferences pref
    where pref.workspace_id=p_workspace_id
      and pref.user_id=p_user_id
      and pref.email_enabled=true
  )
  on conflict(notification_id,user_id) do nothing;
$$;

create or replace function public.proofport_claim_notification_email_deliveries(
  p_limit integer default 25,
  p_lease_seconds integer default 180
)
returns table(
  delivery_id uuid,
  notification_id uuid,
  workspace_id uuid,
  user_id uuid,
  recipient_email text,
  title text,
  message text,
  attempt_count integer,
  max_attempts integer
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'Service role is required';
  end if;

  update public.proofport_notification_deliveries d
  set status='suppressed',
      processing_lease_until=null,
      processing_started_at=null,
      last_error='Email alerts are disabled or no verified account email is available',
      updated_at=now()
  where d.status='queued'
    and (
      not exists (
        select 1 from public.proofport_notification_preferences pref
        where pref.workspace_id=d.workspace_id and pref.user_id=d.user_id and pref.email_enabled=true
      )
      or not exists (
        select 1 from public.profiles p
        where p.id=d.user_id and nullif(trim(p.email),'') is not null
      )
    );

  return query
  with due as (
    select d.id
    from public.proofport_notification_deliveries d
    join public.proofport_notification_preferences pref
      on pref.workspace_id=d.workspace_id and pref.user_id=d.user_id and pref.email_enabled=true
    join public.profiles p on p.id=d.user_id and nullif(trim(p.email),'') is not null
    where (
      (d.status='queued' and d.next_attempt_at<=now())
      or (d.status='processing' and (d.processing_lease_until is null or d.processing_lease_until<=now()))
    )
    order by d.next_attempt_at,d.created_at
    for update of d skip locked
    limit greatest(1,least(coalesce(p_limit,25),100))
  ),
  claimed as (
    update public.proofport_notification_deliveries d
    set status='processing',
        attempt_count=least(d.attempt_count+1,d.max_attempts),
        processing_started_at=now(),
        processing_lease_until=now()+make_interval(secs=>greatest(30,least(coalesce(p_lease_seconds,180),900))),
        updated_at=now(),
        last_error=null
    from due
    where d.id=due.id
    returning d.id,d.notification_id,d.workspace_id,d.user_id,d.attempt_count,d.max_attempts
  )
  select c.id,c.notification_id,c.workspace_id,c.user_id,
         p.email,n.title,n.message,c.attempt_count,c.max_attempts
  from claimed c
  join public.profiles p on p.id=c.user_id
  join public.proofport_notifications n on n.id=c.notification_id;
end;
$$;

create or replace function public.proofport_mark_notification_email_sent(
  p_delivery_id uuid,
  p_provider_message_id text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_row public.proofport_notification_deliveries%rowtype;
begin
  if coalesce(auth.role(),'') <> 'service_role' then raise exception 'Service role is required'; end if;
  update public.proofport_notification_deliveries
  set status='sent',
      provider_message_id=left(coalesce(p_provider_message_id,''),200),
      sent_at=now(),updated_at=now(),last_error=null,
      processing_started_at=null,processing_lease_until=null
  where id=p_delivery_id and status='processing'
  returning * into v_row;
  if not found then raise exception 'Email delivery is not currently claimed'; end if;
  return jsonb_build_object('status',v_row.status,'delivery_id',v_row.id,'sent_at',v_row.sent_at);
end;
$$;

create or replace function public.proofport_mark_notification_email_retry(
  p_delivery_id uuid,
  p_error text,
  p_retry_after_seconds integer default 60
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_row public.proofport_notification_deliveries%rowtype;
begin
  if coalesce(auth.role(),'') <> 'service_role' then raise exception 'Service role is required'; end if;
  update public.proofport_notification_deliveries
  set status=case when attempt_count>=max_attempts then 'failed' else 'queued' end,
      last_error=left(coalesce(nullif(trim(p_error),''),'Temporary email-delivery failure'),1000),
      next_attempt_at=case when attempt_count>=max_attempts then next_attempt_at
        else now()+make_interval(secs=>greatest(30,least(coalesce(p_retry_after_seconds,60),3600))) end,
      processing_started_at=null,processing_lease_until=null,updated_at=now()
  where id=p_delivery_id and status='processing'
  returning * into v_row;
  if not found then raise exception 'Email delivery is not currently claimed'; end if;
  return jsonb_build_object('status',v_row.status,'attempt_count',v_row.attempt_count,
    'max_attempts',v_row.max_attempts,'next_attempt_at',v_row.next_attempt_at);
end;
$$;

create or replace function public.proofport_replay_failed_notification_email(p_delivery_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare v_row public.proofport_notification_deliveries%rowtype;
begin
  if coalesce(auth.role(),'') <> 'service_role' then raise exception 'Service role is required'; end if;
  update public.proofport_notification_deliveries
  set status='queued',attempt_count=0,next_attempt_at=now(),
      last_error=null,manual_replay_count=manual_replay_count+1,updated_at=now()
  where id=p_delivery_id and status='failed' and manual_replay_count<3
  returning * into v_row;
  if not found then raise exception 'Only failed email deliveries with replay allowance can be replayed'; end if;
  return jsonb_build_object('status',v_row.status,'manual_replay_count',v_row.manual_replay_count,
    'next_attempt_at',v_row.next_attempt_at);
end;
$$;

revoke all on function proofport_private.queue_notification_email(uuid,uuid,uuid) from public,anon,authenticated;
revoke all on function public.proofport_claim_notification_email_deliveries(integer,integer) from public,anon,authenticated;
revoke all on function public.proofport_mark_notification_email_sent(uuid,text) from public,anon,authenticated;
revoke all on function public.proofport_mark_notification_email_retry(uuid,text,integer) from public,anon,authenticated;
revoke all on function public.proofport_replay_failed_notification_email(uuid) from public,anon,authenticated;
grant execute on function public.proofport_claim_notification_email_deliveries(integer,integer) to service_role;
grant execute on function public.proofport_mark_notification_email_sent(uuid,text) to service_role;
grant execute on function public.proofport_mark_notification_email_retry(uuid,text,integer) to service_role;
grant execute on function public.proofport_replay_failed_notification_email(uuid) to service_role;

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
      v_event_type := 'document_uploaded'; v_title := 'New evidence uploaded';
      v_message := coalesce(v_new->>'name','A document') || ' was added to the workspace evidence vault.';
    elsif v_new->>'storage_path' is distinct from v_old->>'storage_path' then
      v_event_type := 'document_replaced'; v_title := 'Evidence document replaced';
      v_message := coalesce(v_new->>'name','A document') || ' has a new current file version.';
    elsif (v_new->>'name',v_new->>'category',v_new->>'issuer',v_new->>'issue_date',v_new->>'expiry_date',v_new->>'note')
      is distinct from (v_old->>'name',v_old->>'category',v_old->>'issuer',v_old->>'issue_date',v_old->>'expiry_date',v_old->>'note') then
      v_event_type := 'document_metadata_updated'; v_title := 'Evidence details updated';
      v_message := coalesce(v_new->>'name','A document') || ' metadata or validity dates were updated.';
    else return new; end if;
    v_metadata := jsonb_build_object('document_name',v_new->>'name','category',v_new->>'category');
  elsif tg_table_name='supplier_profiles' then
    v_entity_type := 'business_profile';
    if tg_op='INSERT' then
      v_event_type := 'business_profile_created'; v_title := 'Business profile created';
      v_message := 'The supplier business profile was created.';
    elsif (v_new->>'business_name',v_new->>'legal_name',v_new->>'registration_ref',v_new->>'sector',v_new->>'country',v_new->>'contact_email',v_new->>'telephone',v_new->>'website')
      is distinct from (v_old->>'business_name',v_old->>'legal_name',v_old->>'registration_ref',v_old->>'sector',v_old->>'country',v_old->>'contact_email',v_old->>'telephone',v_old->>'website') then
      v_event_type := 'profile_updated'; v_title := 'Business profile updated';
      v_message := 'The supplier business profile details were updated.';
    else return new; end if;
  elsif tg_table_name='procurement_checklists' then
    v_entity_type := 'checklist';
    if tg_op='INSERT' then
      v_event_type := 'checklist_created'; v_title := 'Buyer checklist created';
      v_message := coalesce(v_new->>'buyer','A buyer') || ' checklist was added for ' || coalesce(v_new->>'opportunity','a procurement opportunity') || '.';
    elsif (v_new->>'buyer',v_new->>'opportunity',v_new->>'deadline',v_new->>'status',v_new->>'description')
      is distinct from (v_old->>'buyer',v_old->>'opportunity',v_old->>'deadline',v_old->>'status',v_old->>'description') then
      v_event_type := 'checklist_updated'; v_title := 'Buyer checklist updated';
      v_message := coalesce(v_new->>'buyer','A buyer') || ' checklist details or status were updated.';
    else return new; end if;
    v_metadata := jsonb_build_object('buyer',v_new->>'buyer','opportunity',v_new->>'opportunity');
  elsif tg_table_name='procurement_requirements' then
    v_entity_type := 'requirement';
    if tg_op='INSERT' then
      v_event_type := 'requirement_added'; v_title := 'Buyer requirement added';
      v_message := coalesce(v_new->>'label','A requirement') || ' was added to a buyer checklist.';
    elsif (v_new->>'label',v_new->>'is_mandatory',v_new->>'validity_rule',v_new->>'additional_conditions')
      is distinct from (v_old->>'label',v_old->>'is_mandatory',v_old->>'validity_rule',v_old->>'additional_conditions') then
      v_event_type := 'requirement_updated'; v_title := 'Buyer requirement updated';
      v_message := coalesce(v_new->>'label','A checklist requirement') || ' was updated.';
    else return new; end if;
  elsif tg_table_name='checklist_requirement_documents' then
    v_entity_type := 'requirement'; v_event_type := 'evidence_mapped';
    v_title := 'Evidence linked to a requirement';
    v_message := 'A document was linked to a buyer checklist requirement.';
  elsif tg_table_name='proofport_requirement_review_events' then
    v_entity_type := 'requirement'; v_event_type := 'requirement_reviewed';
    v_title := 'Requirement review recorded';
    v_message := 'A human review decision was recorded for a buyer checklist requirement.';
    v_metadata := jsonb_build_object('status',v_new->>'status');
  elsif tg_table_name='proofport_subscriptions' then
    v_entity_type := 'subscription';
    if tg_op='INSERT' or (v_new->>'plan_key',v_new->>'status',v_new->>'current_period_end')
      is distinct from (v_old->>'plan_key',v_old->>'status',v_old->>'current_period_end') then
      v_event_type := 'subscription_changed'; v_title := 'Subscription information changed';
      v_message := 'The workspace subscription status or plan information changed.';
    else return new; end if;
  else return new; end if;

  v_event_key := v_entity_type || ':' || coalesce(v_entity_id,'unknown') || ':' ||
    v_event_type || ':' || v_now_text;

  insert into public.proofport_notifications(
    workspace_id,user_id,document_id,notification_type,expiry_date,title,message,
    entity_type,entity_id,metadata,event_key,in_app_enabled
  )
  select v_workspace_id,wm.user_id,v_document_id,v_event_type,null,v_title,v_message,
    v_entity_type,v_entity_id,v_metadata,v_event_key,coalesce(pref.in_app_enabled,true)
  from public.workspace_members wm
  left join public.proofport_notification_preferences pref
    on pref.workspace_id=wm.workspace_id and pref.user_id=wm.user_id
  where wm.workspace_id=v_workspace_id
    and (coalesce(pref.in_app_enabled,true) or coalesce(pref.email_enabled,false))
  on conflict (workspace_id,user_id,event_key) where event_key is not null do nothing;

  insert into public.proofport_notification_deliveries(notification_id,workspace_id,user_id)
  select n.id,n.workspace_id,n.user_id
  from public.proofport_notifications n
  join public.proofport_notification_preferences pref
    on pref.workspace_id=n.workspace_id and pref.user_id=n.user_id and pref.email_enabled=true
  where n.workspace_id=v_workspace_id and n.event_key=v_event_key
  on conflict(notification_id,user_id) do nothing;

  return new;
end;
$$;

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
  select d.workspace_id::text || ':' || d.id || ':' || target.notification_type || ':' || d.expiry_date::text,
    d.workspace_id,d.id,target.notification_type,d.expiry_date,(d.expiry_date-target.days_before)::date
  from public.documents d
  cross join (values (30,'expires_in_30_days'),(7,'expires_in_7_days'),(0,'expired')) as target(days_before,notification_type)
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
      if not exists(select 1 from public.documents d
        where d.id=v_job.document_id and d.workspace_id=v_job.workspace_id and d.expiry_date=v_job.expiry_date) then
        update public.proofport_notification_jobs
        set status='processed',processed_at=now(),last_error=null where id=v_job.id;
      else
        insert into public.proofport_notifications(
          workspace_id,user_id,document_id,notification_type,expiry_date,title,message,in_app_enabled
        )
        select v_job.workspace_id,wm.user_id,v_job.document_id,v_job.notification_type,v_job.expiry_date,
          case v_job.notification_type
            when 'expired' then 'Supplier document has expired'
            when 'expires_in_7_days' then 'Supplier document expires in 7 days'
            else 'Supplier document renewal due in 30 days' end,
          d.name || case v_job.notification_type
            when 'expired' then ' expired on ' || to_char(v_job.expiry_date,'DD Mon YYYY') || '. Review and replace the file if needed.'
            when 'expires_in_7_days' then ' expires on ' || to_char(v_job.expiry_date,'DD Mon YYYY') || '. Renewal is due soon.'
            else ' expires on ' || to_char(v_job.expiry_date,'DD Mon YYYY') || '. Plan the renewal and update the evidence vault.' end,
          coalesce(pref.in_app_enabled,true)
        from public.workspace_members wm
        join public.documents d on d.workspace_id=wm.workspace_id and d.id=v_job.document_id
        left join public.proofport_notification_preferences pref
          on pref.workspace_id=wm.workspace_id and pref.user_id=wm.user_id
        where wm.workspace_id=v_job.workspace_id and d.expiry_date=v_job.expiry_date
          and (coalesce(pref.in_app_enabled,true) or coalesce(pref.email_enabled,false))
        on conflict(workspace_id,user_id,document_id,notification_type,expiry_date) do nothing;

        insert into public.proofport_notification_deliveries(notification_id,workspace_id,user_id)
        select n.id,n.workspace_id,n.user_id
        from public.proofport_notifications n
        join public.proofport_notification_preferences pref
          on pref.workspace_id=n.workspace_id and pref.user_id=n.user_id and pref.email_enabled=true
        where n.workspace_id=v_job.workspace_id and n.document_id=v_job.document_id
          and n.notification_type=v_job.notification_type and n.expiry_date=v_job.expiry_date
        on conflict(notification_id,user_id) do nothing;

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

revoke all on function proofport_private.notify_workspace_activity() from public,anon,authenticated;
revoke all on function proofport_private.run_expiry_notification_worker(integer) from public,anon,authenticated;
grant execute on function proofport_private.run_expiry_notification_worker(integer) to service_role;

comment on table public.proofport_notification_deliveries is
  'Opt-in ProofPort email delivery queue. It stores notification/user references only, not email body copies or external provider credentials.';
comment on function public.proofport_claim_notification_email_deliveries(integer,integer) is
  'Atomically leases due opt-in ProofPort email deliveries to the service role.';
comment on function public.proofport_replay_failed_notification_email(uuid) is
  'Allows at most three service-role replays of a failed ProofPort email notification.';
commit;
