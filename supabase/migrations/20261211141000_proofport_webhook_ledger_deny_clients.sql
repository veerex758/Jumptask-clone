-- Explicitly deny all browser client access to the webhook event ledger.
-- The server-side service_role continues to use its direct grants and bypasses RLS.
drop policy if exists proofport_webhook_events_deny_clients on public.proofport_webhook_events;
create policy proofport_webhook_events_deny_clients
on public.proofport_webhook_events
for all to anon, authenticated
using (false)
with check (false);

revoke all on public.proofport_webhook_events from public, anon, authenticated;
grant select, insert, update, delete on public.proofport_webhook_events to service_role;
