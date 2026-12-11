-- ProofPort workspace-level SHA-256 uniqueness regression.
-- Synthetic users, workspaces and documents are rolled back.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('94949494-9494-4949-8949-949494949494','authenticated','authenticated','proofport-hash-a@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Hash Supplier A"}'::jsonb,now(),now()),
 ('95959595-9595-4959-8959-959595959595','authenticated','authenticated','proofport-hash-b@example.invalid',now(),'{"provider":"email","providers":["email"]}'::jsonb,'{"full_name":"Hash Supplier B"}'::jsonb,now(),now());

select set_config('proofport.hash.workspace_a',
 (select workspace_id::text from public.workspace_members where user_id='94949494-9494-4949-8949-949494949494' and role='owner' limit 1),true);
select set_config('proofport.hash.workspace_b',
 (select workspace_id::text from public.workspace_members where user_id='95959595-9595-4959-8959-959595959595' and role='owner' limit 1),true);

set local role authenticated;
select set_config('request.jwt.claim.sub','94949494-9494-4949-8949-949494949494',true);
select set_config('request.jwt.claims','{"sub":"94949494-9494-4949-8949-949494949494","role":"authenticated"}',true);

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path,content_sha256)
values ('hash-test-a1',current_setting('proofport.hash.workspace_a')::uuid,'Evidence A.pdf',5,'application/pdf',
 current_setting('proofport.hash.workspace_a')||'/hash-test/a1.pdf',repeat('c',64));

do $test$
begin
  begin
    insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path,content_sha256)
    values ('hash-test-a2',current_setting('proofport.hash.workspace_a')::uuid,'Same bytes other name.pdf',5,'application/pdf',
     current_setting('proofport.hash.workspace_a')||'/hash-test/a2.pdf',repeat('c',64));
    raise exception 'Duplicate same-workspace fingerprint unexpectedly succeeded';
  exception when unique_violation then
    null;
  end;
end
$test$;

select set_config('request.jwt.claim.sub','95959595-9595-4959-8959-959595959595',true);
select set_config('request.jwt.claims','{"sub":"95959595-9595-4959-8959-959595959595","role":"authenticated"}',true);

insert into public.documents(id,workspace_id,name,size_bytes,mime_type,storage_path,content_sha256)
values ('hash-test-b1',current_setting('proofport.hash.workspace_b')::uuid,'Same bytes other business.pdf',5,'application/pdf',
 current_setting('proofport.hash.workspace_b')||'/hash-test/b1.pdf',repeat('c',64));

do $test$
begin
  -- The second tenant can create the same fingerprint, while RLS hides
  -- the first tenant's row from this authenticated session.
  if (select count(*) from public.documents where content_sha256=repeat('c',64)) <> 1
     or not exists (
       select 1 from public.documents
       where id='hash-test-b1'
         and workspace_id=current_setting('proofport.hash.workspace_b')::uuid
         and content_sha256=repeat('c',64)
     )
     or exists (select 1 from public.documents where id='hash-test-a1') then
    raise exception 'Same bytes in separate workspaces must be allowed and tenant-isolated';
  end if;
  begin
    update public.documents set content_sha256='invalid-hash'
    where id='hash-test-b1';
    raise exception 'Malformed SHA-256 fingerprint unexpectedly succeeded';
  exception when check_violation then
    null;
  end;
end
$test$;

rollback;
