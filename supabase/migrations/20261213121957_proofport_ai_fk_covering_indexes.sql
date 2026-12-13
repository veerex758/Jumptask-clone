-- Covering indexes for ProofPort's composite conversation/member foreign keys.
-- Additive only: no rows are changed or removed.

create index if not exists proofport_ai_messages_conversation_workspace_idx
  on public.proofport_ai_messages (conversation_id, workspace_id);

create index if not exists proofport_ai_messages_workspace_user_idx
  on public.proofport_ai_messages (workspace_id, user_id);

create index if not exists proofport_notification_deliveries_workspace_user_idx
  on public.proofport_notification_deliveries (workspace_id, user_id);
