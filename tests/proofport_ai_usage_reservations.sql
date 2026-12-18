-- Reservation/settlement tests use a synthetic Auth user and roll back all rows.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('79797979-7979-4797-8797-797979797979','authenticated','authenticated','proofport-ai-reservation@example.invalid',now(),
'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"AI Reservation Test"}'::jsonb,now(),now());

select set_config('proofport.ai_reservation.workspace_id',
 (select workspace_id::text from public.workspace_members where user_id='79797979-7979-4797-8797-797979797979' and role='owner' limit 1),true);
select set_config('request.jwt.claim.role','service_role',true);
select set_config('request.jwt.claims','{"role":"service_role"}',true);

select set_config('proofport.ai_reservation.failed_id',
 public.proofport_reserve_ai_request(current_setting('proofport.ai_reservation.workspace_id')::uuid,'79797979-7979-4797-8797-797979797979',1,120)::text,true);

select set_config('proofport.ai_reservation.blocked_while_reserved',
 (public.proofport_reserve_ai_request(current_setting('proofport.ai_reservation.workspace_id')::uuid,'79797979-7979-4797-8797-797979797979',1,120) is null)::text,true);

select set_config('proofport.ai_reservation.failed_released',
 public.proofport_settle_ai_request(current_setting('proofport.ai_reservation.failed_id')::uuid,false,'groq','test-model','provider_timeout')::text,true);

select set_config('proofport.ai_reservation.completed_id',
 public.proofport_reserve_ai_request(current_setting('proofport.ai_reservation.workspace_id')::uuid,'79797979-7979-4797-8797-797979797979',1,120)::text,true);

select set_config('proofport.ai_reservation.completed_settled',
 public.proofport_settle_ai_request(current_setting('proofport.ai_reservation.completed_id')::uuid,true,'groq','test-model',null)::text,true);

select set_config('proofport.ai_reservation.completed_idempotent',
 public.proofport_settle_ai_request(current_setting('proofport.ai_reservation.completed_id')::uuid,true,'groq','test-model',null)::text,true);

select set_config('proofport.ai_reservation.blocked_after_success',
 (public.proofport_reserve_ai_request(current_setting('proofport.ai_reservation.workspace_id')::uuid,'79797979-7979-4797-8797-797979797979',1,120) is null)::text,true);

do $$
begin
  if current_setting('proofport.ai_reservation.failed_id') is null
     or current_setting('proofport.ai_reservation.failed_id') = '' then
    raise exception 'First AI reservation should be created';
  end if;
  if current_setting('proofport.ai_reservation.blocked_while_reserved')::boolean is not true then
    raise exception 'An active reservation must count against the hourly limit';
  end if;
  if current_setting('proofport.ai_reservation.failed_released')::boolean is not true then
    raise exception 'A failed provider request should release its reservation';
  end if;
  if current_setting('proofport.ai_reservation.completed_id') is null
     or current_setting('proofport.ai_reservation.completed_id') = '' then
    raise exception 'A request should be reservable after a previous failure is released';
  end if;
  if current_setting('proofport.ai_reservation.completed_settled')::boolean is not true
     or current_setting('proofport.ai_reservation.completed_idempotent')::boolean is not true then
    raise exception 'Successful settlement should be recorded and idempotent';
  end if;
  if current_setting('proofport.ai_reservation.blocked_after_success')::boolean is not true then
    raise exception 'A delivered AI response must consume the hourly request allowance';
  end if;
  if has_function_privilege('authenticated','public.proofport_reserve_ai_request(uuid,uuid,integer,integer)','EXECUTE')
     or has_function_privilege('anon','public.proofport_settle_ai_request(uuid,boolean,text,text,text)','EXECUTE') then
    raise exception 'AI reservation functions must remain service-role only';
  end if;
end $$;

select jsonb_build_object(
  'failed_request_released', current_setting('proofport.ai_reservation.failed_released')::boolean,
  'active_reservation_counts', current_setting('proofport.ai_reservation.blocked_while_reserved')::boolean,
  'successful_request_consumes_allowance', current_setting('proofport.ai_reservation.blocked_after_success')::boolean,
  'settlement_is_idempotent', current_setting('proofport.ai_reservation.completed_idempotent')::boolean,
  'failed_rows', (select count(*) from public.proofport_ai_usage where user_id='79797979-7979-4797-8797-797979797979' and reservation_status='released'),
  'completed_rows', (select count(*) from public.proofport_ai_usage where user_id='79797979-7979-4797-8797-797979797979' and reservation_status='completed')
) as proofport_ai_reservation_results;

rollback;
