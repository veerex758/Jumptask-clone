-- ProofPort workspace membership security test.
-- Synthetic accounts and workspaces are rolled back at the end.

begin;
insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('73737373-7373-4737-8737-737373737373','authenticated','authenticated','proofport-member-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Member Test A"}'::jsonb,now(),now()),
 ('74747474-7474-4747-8747-747474747474','authenticated','authenticated','proofport-member-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Member Test B"}'::jsonb,now(),now());

select set_config('proofport.member.workspace_a',
  (select workspace_id::text from public.workspace_members where user_id='73737373-7373-4737-8737-737373737373' and role='owner' limit 1),true);
select set_config('proofport.member.workspace_b',
  (select workspace_id::text from public.workspace_members where user_id='74747474-7474-4747-8747-747474747474' and role='owner' limit 1),true);

set local role authenticated;
select set_config('request.jwt.claim.sub','73737373-7373-4737-8737-737373737373',true);
select set_config('request.jwt.claims','{"sub":"73737373-7373-4737-8737-737373737373","role":"authenticated"}',true);

select set_config('proofport.member.own_membership_rows',
  (select count(*)::text from public.workspace_members where user_id='73737373-7373-4737-8737-737373737373'),true);
select set_config('proofport.member.cross_membership_rows',
  (select count(*)::text from public.workspace_members where user_id='74747474-7474-4747-8747-747474747474'),true);
select set_config('proofport.member.insert_granted',
  has_table_privilege('authenticated','public.workspace_members','INSERT')::text,true);
select set_config('proofport.member.update_granted',
  has_table_privilege('authenticated','public.workspace_members','UPDATE')::text,true);
select set_config('proofport.member.delete_granted',
  has_table_privilege('authenticated','public.workspace_members','DELETE')::text,true);
select set_config('proofport.member.create_workspace_rpc_granted',
  has_function_privilege('authenticated','public.proofport_create_workspace(text)','EXECUTE')::text,true);
reset role;

do $$
begin
  if current_setting('proofport.member.own_membership_rows')::int <> 1 then
    raise exception 'Member should be able to read their own workspace membership';
  end if;
  if current_setting('proofport.member.cross_membership_rows')::int <> 0 then
    raise exception 'Member can read another user workspace membership';
  end if;
  if current_setting('proofport.member.insert_granted')::boolean
     or current_setting('proofport.member.update_granted')::boolean
     or current_setting('proofport.member.delete_granted')::boolean then
    raise exception 'Authenticated users must not directly write workspace membership rows';
  end if;
  if not current_setting('proofport.member.create_workspace_rpc_granted')::boolean then
    raise exception 'Authenticated user workspace creation RPC is not executable';
  end if;
end $$;

select jsonb_build_object(
 'own_membership_rows',current_setting('proofport.member.own_membership_rows')::int,
 'cross_membership_rows',current_setting('proofport.member.cross_membership_rows')::int,
 'direct_insert_granted',current_setting('proofport.member.insert_granted')::boolean,
 'direct_update_granted',current_setting('proofport.member.update_granted')::boolean,
 'direct_delete_granted',current_setting('proofport.member.delete_granted')::boolean,
 'owner_scoped_create_workspace_rpc_granted',current_setting('proofport.member.create_workspace_rpc_granted')::boolean
) as proofport_membership_security_results;
rollback;
