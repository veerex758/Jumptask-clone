-- Persistent, user-private ProofPort procurement assistant conversations.
-- Conversation ownership is scoped to the active supplier workspace and the creating member.

create table if not exists public.proofport_ai_conversations (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  created_by uuid not null,
  title text not null default 'New conversation',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_message_at timestamptz not null default now(),
  constraint proofport_ai_conversations_title_check
    check (char_length(btrim(title)) between 1 and 120),
  constraint proofport_ai_conversations_owner_fk
    foreign key (workspace_id, created_by)
    references public.workspace_members(workspace_id, user_id)
    on delete cascade,
  constraint proofport_ai_conversations_id_workspace_unique
    unique (id, workspace_id)
);

create table if not exists public.proofport_ai_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null,
  workspace_id uuid not null,
  user_id uuid not null,
  role text not null,
  content text not null,
  created_at timestamptz not null default now(),
  constraint proofport_ai_messages_role_check
    check (role in ('user', 'assistant')),
  constraint proofport_ai_messages_content_check
    check (char_length(btrim(content)) between 1 and 25000),
  constraint proofport_ai_messages_conversation_fk
    foreign key (conversation_id, workspace_id)
    references public.proofport_ai_conversations(id, workspace_id)
    on delete cascade,
  constraint proofport_ai_messages_member_fk
    foreign key (workspace_id, user_id)
    references public.workspace_members(workspace_id, user_id)
    on delete cascade
);

create index if not exists proofport_ai_conversations_owner_recent_idx
  on public.proofport_ai_conversations(workspace_id, created_by, updated_at desc);

create index if not exists proofport_ai_messages_conversation_recent_idx
  on public.proofport_ai_messages(conversation_id, created_at desc, id desc);

alter table public.proofport_ai_conversations enable row level security;
alter table public.proofport_ai_messages enable row level security;

revoke all on table public.proofport_ai_conversations from anon, authenticated;
revoke all on table public.proofport_ai_messages from anon, authenticated;

grant select, insert, delete on table public.proofport_ai_conversations to authenticated;
grant select, insert on table public.proofport_ai_messages to authenticated;
grant all on table public.proofport_ai_conversations to service_role;
grant all on table public.proofport_ai_messages to service_role;

drop policy if exists proofport_ai_conversations_select_own on public.proofport_ai_conversations;
create policy proofport_ai_conversations_select_own
  on public.proofport_ai_conversations
  for select
  to authenticated
  using (created_by = (select auth.uid()));

drop policy if exists proofport_ai_conversations_insert_own on public.proofport_ai_conversations;
create policy proofport_ai_conversations_insert_own
  on public.proofport_ai_conversations
  for insert
  to authenticated
  with check (
    created_by = (select auth.uid())
    and exists (
      select 1
      from public.workspace_members member
      where member.workspace_id = proofport_ai_conversations.workspace_id
        and member.user_id = (select auth.uid())
    )
  );

drop policy if exists proofport_ai_conversations_delete_own on public.proofport_ai_conversations;
create policy proofport_ai_conversations_delete_own
  on public.proofport_ai_conversations
  for delete
  to authenticated
  using (created_by = (select auth.uid()));

drop policy if exists proofport_ai_messages_select_own on public.proofport_ai_messages;
create policy proofport_ai_messages_select_own
  on public.proofport_ai_messages
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.proofport_ai_conversations conversation
      where conversation.id = proofport_ai_messages.conversation_id
        and conversation.workspace_id = proofport_ai_messages.workspace_id
        and conversation.created_by = (select auth.uid())
    )
  );

drop policy if exists proofport_ai_messages_insert_user_own on public.proofport_ai_messages;
create policy proofport_ai_messages_insert_user_own
  on public.proofport_ai_messages
  for insert
  to authenticated
  with check (
    role = 'user'
    and user_id = (select auth.uid())
    and exists (
      select 1
      from public.proofport_ai_conversations conversation
      where conversation.id = proofport_ai_messages.conversation_id
        and conversation.workspace_id = proofport_ai_messages.workspace_id
        and conversation.created_by = (select auth.uid())
    )
  );

comment on table public.proofport_ai_conversations is
  'Private, persistent procurement assistant conversation threads owned by one workspace member.';
comment on table public.proofport_ai_messages is
  'Persistent user and assistant messages. Assistant inserts are performed server-side; browser users can insert only their own user messages.';
