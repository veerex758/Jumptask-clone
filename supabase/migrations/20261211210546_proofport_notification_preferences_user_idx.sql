-- Support the Auth user_id foreign-key cascade on notification preferences.
-- ProofPort-only, additive and non-destructive.
begin;
create index if not exists proofport_notification_preferences_user_id_idx
  on public.proofport_notification_preferences(user_id);
commit;
