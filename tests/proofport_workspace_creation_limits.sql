-- Account-level workspace creation caps. All synthetic users and workspaces
-- are rolled back at the end of the test.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values ('80808080-8080-4080-8080-808080808080','authenticated','authenticated','proofport-workspace-limit@example.invalid',now(),
'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Workspace Limit Test"}'::jsonb,now(),now());

select set_config('proofport.workspace_limit.user_id','80808080-8080-4080-8080-808080808080',true);
select set_config('proofport.workspace_limit.initial_workspace_id',
 (select workspace_id::text from public.workspace_members where user_id=current_setting('proofport.workspace_limit.user_id')::uuid and role='owner' limit 1),true);

set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('proofport.workspace_limit.user_id'),true);
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('proofport.workspace_limit.user_id'),'role','authenticated')::text,true);

do $$
declare
  free_blocked boolean := false;
begin
  begin
    perform public.proofport_create_workspace('Second free workspace');
  exception when raise_exception then
    if sqlerrm like 'Free accounts can own one supplier workspace.%' then
      free_blocked := true;
    else
      raise;
    end if;
  end;
  if not free_blocked then
    raise exception 'A free account must not create a second owned workspace';
  end if;
end $$;
reset role;

update public.proofport_subscriptions
set plan_key='consultant',status='active',current_period_end=now()+interval '30 days'
where workspace_id=current_setting('proofport.workspace_limit.initial_workspace_id')::uuid;

set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('proofport.workspace_limit.user_id'),true);
select set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('proofport.workspace_limit.user_id'),'role','authenticated')::text,true);

select set_config('proofport.workspace_limit.created_ids',
  array_to_string(array[
    public.proofport_create_workspace('Paid workspace 2')::text,
    public.proofport_create_workspace('Paid workspace 3')::text,
    public.proofport_create_workspace('Paid workspace 4')::text,
    public.proofport_create_workspace('Paid workspace 5')::text
  ],','),true);

do $$
declare
  paid_blocked boolean := false;
begin
  begin
    perform public.proofport_create_workspace('Paid workspace 6');
  exception when raise_exception then
    if sqlerrm like 'This paid account has reached its five-workspace limit.%' then
      paid_blocked := true;
    else
      raise;
    end if;
  end;
  if not paid_blocked then
    raise exception 'A paid account must not exceed five owned workspaces';
  end if;
end $$;
reset role;

do $$
begin
  if (select count(*) from public.workspaces where owner_id=current_setting('proofport.workspace_limit.user_id')::uuid) <> 5 then
    raise exception 'The paid workspace cap should permit exactly five account-owned workspaces';
  end if;
end $$;

select jsonb_build_object(
  'free_second_workspace_blocked',true,
  'paid_workspace_ids_created',string_to_array(current_setting('proofport.workspace_limit.created_ids'),','),
  'paid_sixth_workspace_blocked',true,
  'owned_workspace_count',(select count(*) from public.workspaces where owner_id=current_setting('proofport.workspace_limit.user_id')::uuid)
) as proofport_workspace_limit_results;

rollback;
