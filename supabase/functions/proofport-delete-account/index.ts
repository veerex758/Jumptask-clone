import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const BUCKETS = ["proofport-documents", "proofport-quarantine"];

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
}
function keyFromBundle(name: string, legacyName: string): string {
  const legacy = Deno.env.get(legacyName);
  if (legacy) return legacy;
  try { return JSON.parse(Deno.env.get(name) || "{}").default || ""; } catch { return ""; }
}
function serviceKey(): string {
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}").default || ""; } catch { return ""; }
}
function getAuthTime(token: string): number | null {
  try {
    const payload = token.split(".")[1];
    if (!payload) return null;
    const normalized = payload.replace(/-/g, "+").replace(/_/g, "/");
    const claims = JSON.parse(atob(normalized.padEnd(Math.ceil(normalized.length / 4) * 4, "=")));
    return Number.isFinite(Number(claims.auth_time)) ? Number(claims.auth_time) : null;
  } catch { return null; }
}
async function collectPaths(admin: any, bucket: string, prefix: string): Promise<string[]> {
  const paths: string[] = [];
  const pending = [prefix];
  while (pending.length) {
    const current = pending.pop()!;
    let offset = 0;
    while (true) {
      const { data, error } = await admin.storage.from(bucket).list(current, {
        limit: 1000, offset, sortBy: { column: "name", order: "asc" },
      });
      if (error) throw new Error("Storage objects could not be enumerated safely");
      const items = Array.isArray(data) ? data : [];
      for (const item of items) {
        const path = current ? current + "/" + item.name : item.name;
        if (item.id || item.metadata) paths.push(path);
        else pending.push(path);
      }
      if (items.length < 1000) break;
      offset += items.length;
    }
  }
  return paths;
}
async function removePaths(admin: any, bucket: string, paths: string[]) {
  for (let i = 0; i < paths.length; i += 1000) {
    const { error } = await admin.storage.from(bucket).remove(paths.slice(i, i + 1000));
    if (error) throw new Error("Private files could not all be removed safely");
  }
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const authorization = request.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign in is required" }, 401);
  const token = authorization.slice(7);
  const authTime = getAuthTime(token);
  if (!authTime || Date.now() / 1000 - authTime > 10 * 60 || authTime > Date.now() / 1000 + 60) {
    return json({ error: "For security, sign in again with your password before deleting your account." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const publishableKey = keyFromBundle("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const privilegedKey = serviceKey();
  if (!supabaseUrl || !publishableKey || !privilegedKey) return json({ error: "Account deletion is not configured" }, 503);

  let input: { confirmation?: string };
  try {
    const raw = await request.text();
    if (raw.length > 2000) return json({ error: "Request body is too large" }, 413);
    input = JSON.parse(raw);
  } catch {
    return json({ error: "Request body must be valid JSON" }, 400);
  }
  if (input.confirmation !== "DELETE") return json({ error: "Type DELETE to confirm account removal" }, 400);

  const userClient = createClient(supabaseUrl, publishableKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  const actor = authData?.user;
  if (authError || !actor) return json({ error: "Your sign-in session is invalid or expired" }, 401);

  const admin = createClient(supabaseUrl, privilegedKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: ownedWorkspaces, error: ownedError } = await admin.from("workspaces").select("id,name").eq("owner_id", actor.id);
  if (ownedError) return json({ error: "Owned workspaces could not be checked. No data was removed." }, 503);
  const ownedIds = (ownedWorkspaces || []).map((row: { id: string }) => row.id);

  for (const workspaceId of ownedIds) {
    const { data: members, error } = await admin.from("workspace_members").select("user_id").eq("workspace_id", workspaceId);
    if (error) return json({ error: "Workspace members could not be checked. No data was removed." }, 503);
    if ((members || []).some((member: { user_id: string }) => member.user_id !== actor.id)) {
      return json({
        error: "This account owns a workspace with other members. Transfer ownership before deleting the account. No data was removed.",
      }, 409);
    }
  }

  // Keep account deletion conservative: the user must first leave every
  // workspace they do not own. This avoids deleting or orphaning files in
  // another team's shared workspace and avoids relying on direct SQL access
  // to Supabase's internal storage schema.
  const { data: memberships, error: membershipError } = await admin.from("workspace_members")
    .select("workspace_id").eq("user_id", actor.id);
  if (membershipError) return json({ error: "Workspace memberships could not be checked. No data was removed." }, 503);
  const ownedSet = new Set(ownedIds);
  const sharedMemberships = (memberships || []).filter(
    (item: { workspace_id: string }) => !ownedSet.has(item.workspace_id),
  );
  if (sharedMemberships.length) {
    return json({
      error: "This account still belongs to a workspace owned by another team. Ask its owner to remove your membership first. No data was removed.",
      shared_workspaces: sharedMemberships.length,
    }, 409);
  }

  try {
    // Delete all objects belonging to the sole-member workspaces through the
    // Storage API (never SQL DELETE on storage.objects).
    for (const workspaceId of ownedIds) {
      for (const bucket of BUCKETS) {
        const paths = await collectPaths(admin, bucket, workspaceId);
        if (paths.length > 10000) {
          throw new Error("This workspace has more than 10,000 stored objects and requires assisted deletion.");
        }
        await removePaths(admin, bucket, paths);
      }
    }
  } catch (error) {
    console.error("ProofPort account-deletion storage cleanup failed", error);
    return json({ error: "Private files could not all be removed. The account was not deleted; contact support before retrying." }, 503);
  }

  const { error: deleteError } = await admin.auth.admin.deleteUser(actor.id);
  if (deleteError) {
    console.error("ProofPort Auth account deletion failed", deleteError.message);
    return json({ error: "Storage cleanup completed, but account deletion did not finish. Contact support before signing up again." }, 503);
  }
  return json({ success: true, message: "ProofPort account and owned workspace data deleted." }, 200);
});
