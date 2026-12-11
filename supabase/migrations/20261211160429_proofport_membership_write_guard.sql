-- Direct membership writes are reserved for trusted server-side paths.
-- Signup trigger and proofport_create_workspace are SECURITY DEFINER.
-- The JWT-verified proofport-manage-members Edge Function uses service_role.
revoke all on public.workspace_members from public, anon, authenticated;
grant select on public.workspace_members to authenticated;
grant all on public.workspace_members to service_role;
