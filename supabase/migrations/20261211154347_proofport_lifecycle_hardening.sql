-- Harden ProofPort lifecycle table access and index all new foreign keys.
drop policy if exists proofport_notification_jobs_deny_authenticated on public.proofport_notification_jobs;
create policy proofport_notification_jobs_deny_authenticated
on public.proofport_notification_jobs for all to authenticated
using (false)
with check (false);

create index if not exists proofport_document_versions_document_fk_idx
  on public.proofport_document_versions(document_id, workspace_id);
create index if not exists proofport_document_versions_uploaded_by_idx
  on public.proofport_document_versions(uploaded_by)
  where uploaded_by is not null;

create index if not exists proofport_vendor_passports_workspace_fk_idx
  on public.proofport_vendor_passports(workspace_id);
create index if not exists proofport_vendor_passports_created_by_idx
  on public.proofport_vendor_passports(created_by);
create index if not exists proofport_vendor_passports_revoked_by_idx
  on public.proofport_vendor_passports(revoked_by)
  where revoked_by is not null;

create index if not exists proofport_notification_jobs_workspace_fk_idx
  on public.proofport_notification_jobs(workspace_id);
create index if not exists proofport_notification_jobs_document_fk_idx
  on public.proofport_notification_jobs(document_id, workspace_id);

create index if not exists proofport_notifications_workspace_fk_idx
  on public.proofport_notifications(workspace_id);
create index if not exists proofport_notifications_user_fk_idx
  on public.proofport_notifications(user_id);
create index if not exists proofport_notifications_document_fk_idx
  on public.proofport_notifications(document_id, workspace_id);

comment on policy proofport_notification_jobs_deny_authenticated on public.proofport_notification_jobs is
  'Explicit deny for browser/API users; only the scheduled worker and service role may read or change notification jobs.';
