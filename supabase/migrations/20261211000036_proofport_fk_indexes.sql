-- Add covering indexes for composite foreign keys and workspace ownership filters.
create index if not exists workspaces_owner_id_idx on public.workspaces(owner_id);
create index if not exists activity_records_document_workspace_idx on public.activity_records(document_id, workspace_id);
create index if not exists procurement_requirements_checklist_workspace_fk_idx on public.procurement_requirements(checklist_id, workspace_id);
create index if not exists checklist_map_document_workspace_idx on public.checklist_requirement_documents(document_id, workspace_id);
create index if not exists checklist_map_requirement_workspace_idx on public.checklist_requirement_documents(requirement_id, workspace_id);
create index if not exists checklist_map_workspace_id_idx on public.checklist_requirement_documents(workspace_id);