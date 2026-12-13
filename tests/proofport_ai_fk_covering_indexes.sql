-- Read-only assertions for composite foreign-key covering indexes.

do $proofport_ai_fk_index_test$
declare
  missing_indexes text[];
begin
  select array_agg(expected.index_name order by expected.index_name)
    into missing_indexes
  from (values
    ('proofport_ai_messages', 'proofport_ai_messages_conversation_workspace_idx', 'conversation_id, workspace_id'),
    ('proofport_ai_messages', 'proofport_ai_messages_workspace_user_idx', 'workspace_id, user_id'),
    ('proofport_notification_deliveries', 'proofport_notification_deliveries_workspace_user_idx', 'workspace_id, user_id')
  ) as expected(table_name, index_name, column_list)
  where not exists (
    select 1
    from pg_indexes actual
    where actual.schemaname = 'public'
      and actual.tablename = expected.table_name
      and actual.indexname = expected.index_name
      and position(expected.column_list in replace(actual.indexdef, '"', '')) > 0
  );

  if coalesce(cardinality(missing_indexes), 0) > 0 then
    raise exception 'Missing or incorrectly ordered ProofPort FK indexes: %', array_to_string(missing_indexes, ', ');
  end if;
end;
$proofport_ai_fk_index_test$;

select jsonb_build_object(
  'ai_messages_conversation_workspace_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_ai_messages'
      and indexname='proofport_ai_messages_conversation_workspace_idx'
      and position('(conversation_id, workspace_id)' in replace(indexdef, '"', '')) > 0
  ),
  'ai_messages_workspace_user_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_ai_messages'
      and indexname='proofport_ai_messages_workspace_user_idx'
      and position('(workspace_id, user_id)' in replace(indexdef, '"', '')) > 0
  ),
  'notification_deliveries_workspace_user_index', exists (
    select 1 from pg_indexes where schemaname='public'
      and tablename='proofport_notification_deliveries'
      and indexname='proofport_notification_deliveries_workspace_user_idx'
      and position('(workspace_id, user_id)' in replace(indexdef, '"', '')) > 0
  )
) as proofport_ai_fk_covering_index_results;
