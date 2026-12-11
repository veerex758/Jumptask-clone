-- ProofPort requirement-review RPC integration test.
-- Synthetic accounts/checklist data are rolled back. Run as SQL administrator.
begin;

insert into auth.users(id,aud,role,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
values
 ('91919191-9191-4919-8919-919191919191','authenticated','authenticated','proofport-review-a@example.invalid',now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"full_name":"Review Owner A"}'::jsonb,now(),now()),
 ('92929292-9292-4929-8929-929292929292','authenticated','authenticated','proofport-review-b@example.invalid',now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"full_name":"Review Member B"}'::jsonb,now(),now());

select set_config('proofport.review.workspace_a',
  (select workspace_id::text from public.workspace_members where user_id='91919191-9191-4919-8919-919191919191' and role='owner' limit 1),true);
select set_config('proofport.review.workspace_b',
  (select workspace_id::text from public.workspace_members where user_id='92929292-9292-4929-8929-929292929292' and role='owner' limit 1),true);
select set_config('proofport.review.checklist_id','review-flow-checklist-a',true);
select set_config('proofport.review.requirement_id','review-flow-requirement-a',true);

insert into public.procurement_checklists(id,workspace_id,buyer,opportunity,reviewed_on,source)
values (
 current_setting('proofport.review.checklist_id'),
 current_setting('proofport.review.workspace_a')::uuid,
 'Synthetic Buyer','Synthetic Review Opportunity',current_date,'Synthetic review test'
);
insert into public.procurement_requirements(id,workspace_id,checklist_id,label,sort_order,is_mandatory)
values (
 current_setting('proofport.review.requirement_id'),
 current_setting('proofport.review.workspace_a')::uuid,
 current_setting('proofport.review.checklist_id'),
 'Synthetic registration evidence',1,true
);

-- Owner cannot mark Matched until a document belonging to this workspace is linked.
set local role authenticated;
select set_config('request.jwt.claim.sub','91919191-9191-4919-8919-919191919191',true);
select set_config('request.jwt.claims','{"sub":"91919191-9191-4919-8919-919191919191","role":"authenticated"}',true);
do $review_guard$
begin
  begin
    perform public.proofport_set_requirement_review(
      current_setting('proofport.review.workspace_a')::uuid,
      current_setting('proofport.review.requirement_id'),
      'Matched','Checked against synthetic buyer clause 4.'
    );
    raise exception 'Matched without a linked document unexpectedly succeeded';
  exception when others then
    if sqlerrm = 'Matched without a linked document unexpectedly succeeded' then raise; end if;
    if sqlerrm not ilike '%document must be linked%' then raise; end if;
  end;
end $review_guard$;
reset role;

insert into public.documents(
  id,workspace_id,name,size_bytes,mime_type,category,issuer,issue_date,expiry_date,note,storage_path
) values (
  'review-flow-document-a',
  current_setting('proofport.review.workspace_a')::uuid,
  'Synthetic registration certificate.pdf',128,'application/pdf',
  'Business registration','Synthetic issuer',current_date,current_date+365,
  'Synthetic document for the requirement review integration test',
  current_setting('proofport.review.workspace_a')||'/review-flow-document-a/Synthetic-registration-certificate.pdf'
);
insert into public.checklist_requirement_documents(workspace_id,requirement_id,document_id)
values (
  current_setting('proofport.review.workspace_a')::uuid,
  current_setting('proofport.review.requirement_id'),
  'review-flow-document-a'
);

-- A linked, non-expired workspace document permits the reasoned review.
set local role authenticated;
select set_config('request.jwt.claim.sub','91919191-9191-4919-8919-919191919191',true);
select set_config('request.jwt.claims','{"sub":"91919191-9191-4919-8919-919191919191","role":"authenticated"}',true);
select public.proofport_set_requirement_review(
 current_setting('proofport.review.workspace_a')::uuid,
 current_setting('proofport.review.requirement_id'),
 'Matched','Checked against synthetic buyer clause 4.'
);
select set_config('proofport.review.matched_visible',
  (select count(*)::text from public.proofport_requirement_reviews
   where requirement_id=current_setting('proofport.review.requirement_id') and status='Matched'),true);

-- Expired evidence must not receive a Matched override, even through direct RPC.
reset role;
update public.documents set expiry_date=current_date-1 where id='review-flow-document-a';
set local role authenticated;
select set_config('request.jwt.claim.sub','91919191-9191-4919-8919-919191919191',true);
select set_config('request.jwt.claims','{"sub":"91919191-9191-4919-8919-919191919191","role":"authenticated"}',true);
do $expired_guard$
begin
  begin
    perform public.proofport_set_requirement_review(
      current_setting('proofport.review.workspace_a')::uuid,
      current_setting('proofport.review.requirement_id'),
      'Matched','Expired evidence should be rejected by the database.'
    );
    raise exception 'Matched with expired evidence unexpectedly succeeded';
  exception when others then
    if sqlerrm = 'Matched with expired evidence unexpectedly succeeded' then raise; end if;
    if sqlerrm not ilike '%expired business document%' then raise; end if;
  end;
end
$expired_guard$;
reset role;
update public.documents set expiry_date=current_date+365 where id='review-flow-document-a';
set local role authenticated;
select set_config('request.jwt.claim.sub','91919191-9191-4919-8919-919191919191',true);
select set_config('request.jwt.claims','{"sub":"91919191-9191-4919-8919-919191919191","role":"authenticated"}',true);
select public.proofport_set_requirement_review(
 current_setting('proofport.review.workspace_a')::uuid,
 current_setting('proofport.review.requirement_id'),
 null,'Evidence mapping changed; previous review is cleared.'
);
select set_config('proofport.review.current_override_cleared',
  (select count(*)::text from public.proofport_requirement_reviews
   where requirement_id=current_setting('proofport.review.requirement_id')),true);
select set_config('proofport.review.owner_events',
  (select count(*)::text from public.proofport_requirement_review_events
   where requirement_id=current_setting('proofport.review.requirement_id')),true);
reset role;

-- Tenant B cannot read A's review history or invoke A's review RPC.
set local role authenticated;
select set_config('request.jwt.claim.sub','92929292-9292-4929-8929-929292929292',true);
select set_config('request.jwt.claims','{"sub":"92929292-9292-4929-8929-929292929292","role":"authenticated"}',true);
select set_config('proofport.review.cross_tenant_event_rows',
  (select count(*)::text from public.proofport_requirement_review_events
   where workspace_id=current_setting('proofport.review.workspace_a')::uuid),true);
do $$
begin
  begin
    perform public.proofport_set_requirement_review(
      current_setting('proofport.review.workspace_a')::uuid,
      current_setting('proofport.review.requirement_id'),
      'Matched','Unauthorised cross-tenant test attempt.'
    );
    raise exception 'Cross-tenant review RPC unexpectedly succeeded';
  exception when others then
    if sqlerrm = 'Cross-tenant review RPC unexpectedly succeeded' then raise; end if;
    if sqlerrm not ilike '%do not have permission%' then raise; end if;
  end;
  perform set_config('proofport.review.cross_tenant_rpc_denied','true',true);
end $$;
reset role;

-- Deleting the requirement/checklist must not erase immutable review events.
delete from public.procurement_checklists
where id=current_setting('proofport.review.checklist_id');

select set_config('proofport.review.events_after_delete',
  (select count(*)::text from public.proofport_requirement_review_events
   where workspace_id=current_setting('proofport.review.workspace_a')::uuid
     and requirement_id=current_setting('proofport.review.requirement_id')),true);
select set_config('proofport.review.label_after_delete',
  (select requirement_label from public.proofport_requirement_review_events
   where workspace_id=current_setting('proofport.review.workspace_a')::uuid
     and requirement_id=current_setting('proofport.review.requirement_id')
   order by created_at desc limit 1),true);

do $$
begin
  if current_setting('proofport.review.matched_visible')::int <> 1 then
    raise exception 'Authenticated owner could not read its Matched review';
  end if;
  if current_setting('proofport.review.current_override_cleared')::int <> 0 then
    raise exception 'Clearing a manual review did not remove the current override';
  end if;
  if current_setting('proofport.review.owner_events')::int <> 2 then
    raise exception 'Both review changes were not recorded in audit history';
  end if;
  if current_setting('proofport.review.cross_tenant_event_rows')::int <> 0 then
    raise exception 'Another tenant can read review history';
  end if;
  if current_setting('proofport.review.cross_tenant_rpc_denied') <> 'true' then
    raise exception 'Cross-tenant review RPC was not rejected';
  end if;
  if current_setting('proofport.review.events_after_delete')::int <> 2 then
    raise exception 'Deleting a checklist erased the requirement review history';
  end if;
  if current_setting('proofport.review.label_after_delete') <> 'Synthetic registration evidence' then
    raise exception 'Review history did not preserve its requirement label';
  end if;
  if has_table_privilege('authenticated','public.proofport_requirement_reviews','INSERT')
     or has_table_privilege('authenticated','public.proofport_requirement_review_events','INSERT') then
    raise exception 'Authenticated clients can directly insert review/audit rows';
  end if;
end $$;

select jsonb_build_object(
 'owner_can_mark_matched',current_setting('proofport.review.matched_visible')::int=1,
 'manual_override_cleared',current_setting('proofport.review.current_override_cleared')::int=0,
 'review_events_written',current_setting('proofport.review.owner_events')::int,
 'cross_tenant_event_visibility',current_setting('proofport.review.cross_tenant_event_rows')::int,
 'cross_tenant_rpc_denied',current_setting('proofport.review.cross_tenant_rpc_denied')='true',
 'events_preserved_after_delete',current_setting('proofport.review.events_after_delete')::int,
 'requirement_label_preserved',current_setting('proofport.review.label_after_delete'),
 'client_direct_insert_denied',not has_table_privilege('authenticated','public.proofport_requirement_reviews','INSERT')
   and not has_table_privilege('authenticated','public.proofport_requirement_review_events','INSERT')
) as proofport_requirement_review_flow_results;

rollback;
