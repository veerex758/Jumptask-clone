-- ProofPort configurable checklist completion database integration test.
-- Creates synthetic Auth/workspace rows and rolls every change back.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values (
  '93939393-9393-4939-8939-939393939393',
  'authenticated','authenticated','proofport-checklist-rules@example.invalid',now(),
  '{"provider":"email","providers":["email"]}'::jsonb,
  '{"full_name":"Checklist Rules Test"}'::jsonb,
  now(),now()
);

select set_config(
  'proofport.checklist_rules.workspace_id',
  (select workspace_id::text from public.workspace_members
   where user_id='93939393-9393-4939-8939-939393939393' and role='owner' limit 1),
  true
);

set local role authenticated;
select set_config('request.jwt.claim.sub','93939393-9393-4939-8939-939393939393',true);
select set_config('request.jwt.claims','{"sub":"93939393-9393-4939-8939-939393939393","role":"authenticated"}',true);

insert into public.procurement_checklists(
  id,workspace_id,buyer,opportunity,reviewed_on,source
) values (
  'checklist-rules-db-test',
  current_setting('proofport.checklist_rules.workspace_id')::uuid,
  'Synthetic buyer','Completion rule test',current_date,'Rollback-only database test'
);

do $test$
declare
  actual record;
begin
  select minimum_completion_percent,include_optional_requirements,allow_expiring_soon
  into actual
  from public.procurement_checklists
  where id='checklist-rules-db-test';

  if actual.minimum_completion_percent <> 100
     or actual.include_optional_requirements is distinct from false
     or actual.allow_expiring_soon is distinct from false then
    raise exception 'New checklist defaults do not preserve strict completion policy';
  end if;
end
$test$;

update public.procurement_checklists
set minimum_completion_percent=75,
    include_optional_requirements=true,
    allow_expiring_soon=true
where id='checklist-rules-db-test';

do $test$
declare
  actual record;
begin
  select minimum_completion_percent,include_optional_requirements,allow_expiring_soon
  into actual
  from public.procurement_checklists
  where id='checklist-rules-db-test';

  if actual.minimum_completion_percent <> 75
     or actual.include_optional_requirements is distinct from true
     or actual.allow_expiring_soon is distinct from true then
    raise exception 'Valid per-checklist completion options did not persist';
  end if;
end
$test$;

do $test$
begin
  begin
    update public.procurement_checklists
    set minimum_completion_percent=0
    where id='checklist-rules-db-test';
    raise exception 'Out-of-range completion target unexpectedly succeeded';
  exception when check_violation then
    null;
  end;
end
$test$;

reset role;
rollback;
