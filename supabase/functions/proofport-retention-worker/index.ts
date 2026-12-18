import { withSupabase } from "npm:@supabase/server@1.10.0";

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}
function isoDaysAgo(days: number): string {
  return new Date(Date.now() - days * 86400000).toISOString();
}
async function removeStoragePaths(admin: any, paths: string[]) {
  for (let offset = 0; offset < paths.length; offset += 1000) {
    const { error } = await admin.storage.from("proofport-documents").remove(paths.slice(offset, offset + 1000));
    if (error) throw new Error("Storage cleanup failed");
  }
}

Deno.serve(withSupabase({ auth: "secret" }, async (request: Request, ctx) => {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const admin = ctx.supabaseAdmin;
  const { data: policies, error: policyError } = await admin.from("proofport_retention_policies").select("*");
  if (policyError) return json({ error: "Retention policies could not be loaded" }, 503);

  const summary = { workspaces: 0, documentsDeleted: 0, activityRecordsDeleted: 0, checklistsDeleted: 0, failures: 0 };
  for (const policy of policies || []) {
    const workspaceId = String(policy.workspace_id);
    let documentsDeleted = 0;
    let activityRecordsDeleted = 0;
    let checklistsDeleted = 0;
    let failures = 0;
    try {
      if (Number.isInteger(policy.documents_after_days) && policy.documents_after_days >= 30) {
        const cutoff = isoDaysAgo(policy.documents_after_days);
        const { data: docs, error: docError } = await admin.from("documents")
          .select("id,storage_path").eq("workspace_id", workspaceId).lt("created_at", cutoff);
        if (docError) throw new Error("Document retention lookup failed");
        const ids = (docs || []).map((doc: { id: string }) => doc.id);
        if (ids.length) {
          const { data: versions, error: versionError } = await admin.from("proofport_document_versions")
            .select("storage_path").eq("workspace_id", workspaceId).in("document_id", ids);
          if (versionError) throw new Error("Document version lookup failed");
          const paths = [...new Set([
            ...(docs || []).map((doc: { storage_path: string }) => doc.storage_path),
            ...(versions || []).map((item: { storage_path: string }) => item.storage_path),
          ].filter(Boolean))];
          await removeStoragePaths(admin, paths);
          const { error: deleteDocsError } = await admin.from("documents").delete().eq("workspace_id", workspaceId).in("id", ids);
          if (deleteDocsError) throw new Error("Document metadata cleanup failed");
          documentsDeleted = ids.length;
        }
      }

      if (Number.isInteger(policy.activity_after_days) && policy.activity_after_days >= 30) {
        const cutoff = isoDaysAgo(policy.activity_after_days);
        const { data: stale, error } = await admin.from("activity_records").select("id")
          .eq("workspace_id", workspaceId).lt("created_at", cutoff);
        if (error) throw new Error("Activity retention lookup failed");
        const ids = (stale || []).map((item: { id: string }) => item.id);
        if (ids.length) {
          const { error: deleteError } = await admin.from("activity_records").delete().eq("workspace_id", workspaceId).in("id", ids);
          if (deleteError) throw new Error("Activity retention cleanup failed");
          activityRecordsDeleted = ids.length;
        }
      }

      if (Number.isInteger(policy.checklists_after_days) && policy.checklists_after_days >= 30) {
        const cutoff = isoDaysAgo(policy.checklists_after_days);
        const { data: stale, error } = await admin.from("procurement_checklists").select("id")
          .eq("workspace_id", workspaceId).lt("created_at", cutoff);
        if (error) throw new Error("Checklist retention lookup failed");
        const ids = (stale || []).map((item: { id: string }) => item.id);
        if (ids.length) {
          const { error: deleteError } = await admin.from("procurement_checklists").delete().eq("workspace_id", workspaceId).in("id", ids);
          if (deleteError) throw new Error("Checklist retention cleanup failed");
          checklistsDeleted = ids.length;
        }
      }
    } catch (error) {
      console.error("ProofPort retention policy failed", { workspaceId, message: error instanceof Error ? error.message : "unknown" });
      failures = 1;
    }

    const { error: runError } = await admin.from("proofport_retention_runs").insert({
      workspace_id: workspaceId, documents_deleted: documentsDeleted,
      activity_records_deleted: activityRecordsDeleted, checklists_deleted: checklistsDeleted,
      failures,
    });
    if (runError) {
      console.error("ProofPort retention run record could not be stored", runError.message);
      failures = 1;
    }
    summary.workspaces += 1;
    summary.documentsDeleted += documentsDeleted;
    summary.activityRecordsDeleted += activityRecordsDeleted;
    summary.checklistsDeleted += checklistsDeleted;
    summary.failures += failures;
  }
  return json({ success: summary.failures === 0, ...summary });
}));
