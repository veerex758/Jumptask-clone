-- Recheck email preference and current account address at the final send boundary.
begin;

create or replace function public.proofport_begin_notification_email_attempt(
  p_delivery_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.proofport_notification_deliveries%rowtype;
  v_email text;
  v_email_enabled boolean;
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'Service role is required';
  end if;

  select * into v_row
  from public.proofport_notification_deliveries
  where id=p_delivery_id and status='processing'
  for update;

  if not found then
    raise exception 'Email delivery is not currently claimed';
  end if;

  select pref.email_enabled into v_email_enabled
  from public.proofport_notification_preferences pref
  where pref.workspace_id=v_row.workspace_id and pref.user_id=v_row.user_id;

  select p.email into v_email
  from public.profiles p
  where p.id=v_row.user_id;

  if coalesce(v_email_enabled,false) is not true
     or coalesce(trim(v_email),'') = ''
     or trim(v_email) !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    update public.proofport_notification_deliveries
    set status='suppressed',
        processing_started_at=null,
        processing_lease_until=null,
        last_error='Email alerts are disabled or the current account email address is missing/invalid.',
        updated_at=now()
    where id=p_delivery_id;

    return jsonb_build_object(
      'allowed',false,
      'status','suppressed',
      'reason','email_preference_or_address_invalid'
    );
  end if;

  if v_row.last_provider_attempt_at is not null
     and v_row.last_provider_attempt_at < now()-interval '23 hours' then
    update public.proofport_notification_deliveries
    set status='failed',
        processing_started_at=null,
        processing_lease_until=null,
        last_error='Provider idempotency safety window expired after an uncertain send attempt; operator review required.',
        updated_at=now()
    where id=p_delivery_id;

    return jsonb_build_object(
      'allowed',false,
      'status','failed',
      'reason','provider_idempotency_window_expired',
      'last_provider_attempt_at',v_row.last_provider_attempt_at
    );
  end if;

  update public.proofport_notification_deliveries
  set last_provider_attempt_at=now(),
      updated_at=now()
  where id=p_delivery_id;

  return jsonb_build_object(
    'allowed',true,
    'status','processing',
    'recipient_email',trim(v_email),
    'last_provider_attempt_at',now()
  );
end;
$$;

comment on function public.proofport_begin_notification_email_attempt(uuid) is
  'Final service-role-only send gate: rechecks email opt-in and current account email, and refuses uncertain resends after the 23-hour Resend idempotency safety window.';
commit;
