-- Preserve review audit history after a buyer checklist/requirement is deleted.
-- The current review is a live override and may cascade with its requirement;
-- immutable review events remain as workspace-scoped historical evidence.
begin;
alter table public.proofport_requirement_review_events
  add column if not exists requirement_label text not null default '';
alter table public.proofport_requirement_review_events
  drop constraint if exists proofport_requirement_review_events_requirement_id_fkey;

create or replace function public.proofport_set_requirement_review(
  p_workspace_id uuid,
  p_requirement_id text,
  p_status text,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_role text;
  v_previous_status text;
  v_requirement_label text;
  v_reason text := btrim(coalesce(p_reason, ''));
  v_reviewed_at timestamptz := now();
begin
  if v_actor is null then raise exception 'Authentication is required'; end if;
  if p_status is not null and p_status not in (
    'Matched','Missing','Expired','Expiring soon',
    'Needs manual review','Insufficient information'
  ) then raise exception 'Unsupported requirement review status'; end if;
  if char_length(v_reason) < 6 or char_length(v_reason) > 1000 then
    raise exception 'Provide a review reason between 6 and 1000 characters';
  end if;

  select wm.role into v_role
  from public.workspace_members wm
  where wm.workspace_id = p_workspace_id and wm.user_id = v_actor;
  if v_role is null or v_role not in ('owner','admin','member') then
    raise exception 'You do not have permission to review this workspace requirement';
  end if;

  select pr.label into v_requirement_label
  from public.procurement_requirements pr
  where pr.id = p_requirement_id and pr.workspace_id = p_workspace_id;
  if not found then raise exception 'Requirement does not belong to the selected workspace'; end if;

  select r.status into v_previous_status
  from public.proofport_requirement_reviews r
  where r.workspace_id = p_workspace_id and r.requirement_id = p_requirement_id
  for update;

  if p_status is null then
    delete from public.proofport_requirement_reviews
    where workspace_id = p_workspace_id and requirement_id = p_requirement_id;
  else
    insert into public.proofport_requirement_reviews (
      workspace_id,requirement_id,status,reason,reviewed_by,reviewed_at
    ) values (
      p_workspace_id,p_requirement_id,p_status,v_reason,v_actor,v_reviewed_at
    )
    on conflict (workspace_id,requirement_id) do update
      set status=excluded.status, reason=excluded.reason,
          reviewed_by=excluded.reviewed_by, reviewed_at=excluded.reviewed_at;
  end if;

  insert into public.proofport_requirement_review_events (
    workspace_id,requirement_id,requirement_label,previous_status,new_status,reason,actor_id,created_at
  ) values (
    p_workspace_id,p_requirement_id,v_requirement_label,v_previous_status,p_status,v_reason,v_actor,v_reviewed_at
  );

  return jsonb_build_object(
    'workspace_id',p_workspace_id,'requirement_id',p_requirement_id,
    'previous_status',v_previous_status,'status',p_status,'reason',v_reason,
    'reviewed_by',v_actor,'reviewed_at',v_reviewed_at,'requirement_label',v_requirement_label
  );
end;
$$;
commit;