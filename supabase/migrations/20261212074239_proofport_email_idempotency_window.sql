-- Align ProofPort notification retries with Resend's 24-hour idempotency-key retention.
-- Keep a one-hour safety margin; never re-send an uncertain request outside that window.
begin;

alter table public.proofport_notification_deliveries
  add column if not exists last_provider_attempt_at timestamptz;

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
    'last_provider_attempt_at',now()
  );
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
    and (last_provider_attempt_at is null or last_provider_attempt_at>=now()-interval '23 hours')
  returning * into v_row;
  if not found then
    raise exception 'Email replay is unavailable: it may exceed the provider idempotency safety window or replay limit';
  end if;
  return jsonb_build_object('status',v_row.status,'manual_replay_count',v_row.manual_replay_count,
    'next_attempt_at',v_row.next_attempt_at);
end;
$$;

revoke all on function public.proofport_begin_notification_email_attempt(uuid) from public,anon,authenticated;
grant execute on function public.proofport_begin_notification_email_attempt(uuid) to service_role;
revoke all on function public.proofport_replay_failed_notification_email(uuid) from public,anon,authenticated;
grant execute on function public.proofport_replay_failed_notification_email(uuid) to service_role;

comment on column public.proofport_notification_deliveries.last_provider_attempt_at is
  'Timestamp of the last Resend API attempt; uncertain attempts are not retried/replayed after a 23-hour safety window, within Resend documented 24-hour idempotency retention.';
comment on function public.proofport_begin_notification_email_attempt(uuid) is
  'Records the provider attempt time before sending and refuses uncertain resends after the 23-hour Resend idempotency safety window. Service role only.';
commit;
