-- A Supabase Auth account deletion should cascade through its owned supplier workspace.
alter table public.workspaces drop constraint if exists workspaces_owner_id_fkey;
alter table public.workspaces
  add constraint workspaces_owner_id_fkey
  foreign key (owner_id) references auth.users(id) on delete cascade;