-- Separate read access from editor/deletion roles for ProofPort tenants.
drop policy if exists supplier_profiles_workspace_access on public.supplier_profiles;
drop policy if exists documents_workspace_access on public.documents;
drop policy if exists activity_records_workspace_access on public.activity_records;
drop policy if exists procurement_checklists_workspace_access on public.procurement_checklists;
drop policy if exists procurement_requirements_workspace_access on public.procurement_requirements;
drop policy if exists checklist_requirement_documents_workspace_access on public.checklist_requirement_documents;

create policy supplier_profiles_workspace_read on public.supplier_profiles for select to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = supplier_profiles.workspace_id and wm.user_id = (select auth.uid())));
create policy supplier_profiles_workspace_write on public.supplier_profiles for all to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = supplier_profiles.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')))
with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = supplier_profiles.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')));

create policy documents_workspace_read on public.documents for select to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = documents.workspace_id and wm.user_id = (select auth.uid())));
create policy documents_workspace_write on public.documents for all to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = documents.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')))
with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = documents.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')));

create policy activity_records_workspace_read on public.activity_records for select to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = activity_records.workspace_id and wm.user_id = (select auth.uid())));
create policy activity_records_workspace_write on public.activity_records for all to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = activity_records.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')))
with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = activity_records.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')));

create policy procurement_checklists_workspace_read on public.procurement_checklists for select to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_checklists.workspace_id and wm.user_id = (select auth.uid())));
create policy procurement_checklists_workspace_write on public.procurement_checklists for all to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_checklists.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')))
with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_checklists.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')));

create policy procurement_requirements_workspace_read on public.procurement_requirements for select to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_requirements.workspace_id and wm.user_id = (select auth.uid())));
create policy procurement_requirements_workspace_write on public.procurement_requirements for all to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_requirements.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')))
with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = procurement_requirements.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')));

create policy checklist_requirement_documents_workspace_read on public.checklist_requirement_documents for select to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = checklist_requirement_documents.workspace_id and wm.user_id = (select auth.uid())));
create policy checklist_requirement_documents_workspace_write on public.checklist_requirement_documents for all to authenticated
using (exists (select 1 from public.workspace_members wm where wm.workspace_id = checklist_requirement_documents.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')))
with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = checklist_requirement_documents.workspace_id and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')));

drop policy if exists proofport_documents_insert_member on storage.objects;
drop policy if exists proofport_documents_delete_member on storage.objects;
create policy proofport_documents_insert_editor on storage.objects for insert to authenticated
with check (bucket_id = 'proofport-documents' and exists (
  select 1 from public.workspace_members wm where wm.workspace_id::text = (storage.foldername(name))[1]
  and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin','member')
));
create policy proofport_documents_delete_admin on storage.objects for delete to authenticated
using (bucket_id = 'proofport-documents' and exists (
  select 1 from public.workspace_members wm where wm.workspace_id::text = (storage.foldername(name))[1]
  and wm.user_id = (select auth.uid()) and wm.role in ('owner','admin')
));