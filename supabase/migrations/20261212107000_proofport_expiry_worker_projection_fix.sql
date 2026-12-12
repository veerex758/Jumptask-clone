-- Fix the job-key projection in the configurable expiry reminder worker.
begin;
create or replace function proofport_private.run_expiry_notification_worker(p_limit integer default 100)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_job record;
  v_days_before integer;
  v_processed integer := 0;
begin
  -- Build the union of each member's selected windows. A member with no
  -- preference row retains the original defaults; an empty array disables expiry alerts.
  with workspace_alert_days as (
    select wm.workspace_id,
      array_agg(distinct alert.day_before) filter (where alert.day_before is not null) as days_before
    from public.workspace_members wm
    left join public.proofport_notification_preferences pref
      on pref.workspace_id=wm.workspace_id and pref.user_id=wm.user_id
    left join lateral unnest(coalesce(pref.expiry_alert_days,array[30,7,0]::integer[])) as alert(day_before)
      on true
    group by wm.workspace_id
  )
  insert into public.proofport_notification_jobs(
    job_key,workspace_id,document_id,notification_type,expiry_date,scheduled_for
  )
  select d.workspace_id::text || ':' || d.id || ':' || target_type.notification_type || ':' || d.expiry_date::text,
    d.workspace_id,d.id,target_type.notification_type,d.expiry_date,(d.expiry_date-target.day_before)::date
  from public.documents d
  join workspace_alert_days wad on wad.workspace_id=d.workspace_id
  cross join lateral unnest(coalesce(wad.days_before,array[]::integer[])) as target(day_before)
  cross join lateral (
    select case when target.day_before=0 then 'expired'
      else 'expires_in_' || target.day_before::text || '_days' end as notification_type
  ) as target_type
  where d.expiry_date is not null
    and (d.expiry_date-target.day_before)::date <= current_date
    and (d.expiry_date-target.day_before)::date > current_date-7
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
        v_days_before := case
          when v_job.notification_type='expired' then 0
          else substring(v_job.notification_type from '^expires_in_([0-9]+)_days$')::integer
        end;

        insert into public.proofport_notifications(
          workspace_id,user_id,document_id,notification_type,expiry_date,title,message,in_app_enabled
        )
        select v_job.workspace_id,wm.user_id,v_job.document_id,v_job.notification_type,v_job.expiry_date,
          case when v_days_before=0 then 'Supplier document has expired'
            else 'Supplier document expires in ' || v_days_before::text || ' days' end,
          d.name || case when v_days_before=0
            then ' expired on ' || to_char(v_job.expiry_date,'DD Mon YYYY') || '. Review and replace the file if needed.'
            else ' expires on ' || to_char(v_job.expiry_date,'DD Mon YYYY') || ' (' || v_days_before::text || ' days from this reminder). Plan the renewal and update the evidence vault.'
          end,
          coalesce(pref.in_app_enabled,true)
        from public.workspace_members wm
        join public.documents d on d.workspace_id=wm.workspace_id and d.id=v_job.document_id
        left join public.proofport_notification_preferences pref
          on pref.workspace_id=wm.workspace_id and pref.user_id=wm.user_id
        where wm.workspace_id=v_job.workspace_id and d.expiry_date=v_job.expiry_date
          and v_days_before=any(coalesce(pref.expiry_alert_days,array[30,7,0]::integer[]))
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
comment on function proofport_private.run_expiry_notification_worker(integer) is
  'Processes scheduled expiry reminders using the union of member-selected windows and filters each notification to the recipient preference.';
commit;
