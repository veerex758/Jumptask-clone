-- Replace overlapping FOR ALL + SELECT policies with one policy per operation.
do $$
declare t text;
begin
  foreach t in array array['supplier_profiles','documents','activity_records','procurement_checklists','procurement_requirements','checklist_requirement_documents'] loop
    execute format('drop policy if exists %I on public.%I', t || '_workspace_read', t);
    execute format('drop policy if exists %I on public.%I', t || '_workspace_write', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using (exists (select 1 from public.workspace_members wm where wm.workspace_id = %I.workspace_id and wm.user_id = (select auth.uid())))',
      t || '_workspace_select', t, t
    );
    execute format(
      'create policy %I on public.%I for insert to authenticated with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = %I.workspace_id and wm.user_id = (select auth.uid()) and wm.role in (''owner'',''admin'',''member'')))',
      t || '_workspace_insert', t, t
    );
    execute format(
      'create policy %I on public.%I for update to authenticated using (exists (select 1 from public.workspace_members wm where wm.workspace_id = %I.workspace_id and wm.user_id = (select auth.uid()) and wm.role in (''owner'',''admin'',''member''))) with check (exists (select 1 from public.workspace_members wm where wm.workspace_id = %I.workspace_id and wm.user_id = (select auth.uid()) and wm.role in (''owner'',''admin'',''member'')))',
      t || '_workspace_update', t, t, t
    );
    execute format(
      'create policy %I on public.%I for delete to authenticated using (exists (select 1 from public.workspace_members wm where wm.workspace_id = %I.workspace_id and wm.user_id = (select auth.uid()) and wm.role in (''owner'',''admin'')))',
      t || '_workspace_delete', t, t
    );
  end loop;
end $$;