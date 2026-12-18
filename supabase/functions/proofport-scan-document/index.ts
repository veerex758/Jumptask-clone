import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const QUARANTINE_BUCKET = "proofport-quarantine";
const CLEAN_BUCKET = "proofport-documents";
const MAX_BYTES = 10 * 1024 * 1024;
const ALLOWED_TYPES = new Set([
  "application/pdf",
  "image/jpeg",
  "image/png",
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  "text/csv",
]);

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
function validUuid(value: unknown): value is string {
  return typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}
function safeWorkspacePath(path: unknown, workspaceId: string): path is string {
  if (typeof path !== "string" || path.length < 10 || path.length > 512 || path.includes("\\") || path.includes("\0")) return false;
  const segments = path.split("/");
  return segments[0] === workspaceId && segments.every((segment) => segment.length > 0 && segment !== "." && segment !== "..");
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const authorization = request.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign in is required" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const publishableKey = keyFromBundle("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const privilegedKey = serviceKey();
  if (!supabaseUrl || !publishableKey || !privilegedKey) return json({ error: "Document scanning is not configured" }, 503);

  let input: { workspaceId?: string; quarantinePath?: string; destinationPath?: string; contentType?: string };
  try {
    const raw = await request.text();
    if (raw.length > 4000) return json({ error: "Request body is too large" }, 413);
    input = JSON.parse(raw);
  } catch {
    return json({ error: "Request body must be valid JSON" }, 400);
  }
  if (!validUuid(input.workspaceId)) return json({ error: "A valid workspace is required" }, 400);
  const workspaceId = input.workspaceId;
  const quarantinePath = input.quarantinePath;
  const destinationPath = input.destinationPath;
  if (!safeWorkspacePath(quarantinePath, workspaceId) || !quarantinePath.startsWith(workspaceId + "/_quarantine/")) {
    return json({ error: "Invalid quarantine object path" }, 400);
  }
  if (!safeWorkspacePath(destinationPath, workspaceId) || destinationPath.includes("/_quarantine/")) {
    return json({ error: "Invalid destination object path" }, 400);
  }
  if (!ALLOWED_TYPES.has(String(input.contentType || ""))) return json({ error: "Unsupported document type" }, 415);

  const userClient = createClient(supabaseUrl, publishableKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  const actor = authData?.user;
  if (authError || !actor) return json({ error: "Your sign-in session is invalid or expired" }, 401);

  const admin = createClient(supabaseUrl, privilegedKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: membership, error: membershipError } = await admin.from("workspace_members")
    .select("role").eq("workspace_id", workspaceId).eq("user_id", actor.id).maybeSingle();
  if (membershipError) return json({ error: "Workspace access could not be checked" }, 503);
  if (!membership || !["owner", "admin", "member"].includes(membership.role)) {
    return json({ error: "You do not have permission to upload documents to this workspace" }, 403);
  }

  const scannerUrl = Deno.env.get("PROOFPORT_MALWARE_SCANNER_URL") || "";
  const scannerToken = Deno.env.get("PROOFPORT_MALWARE_SCANNER_TOKEN") || "";
  const removeQuarantine = async () => {
    const { error } = await admin.storage.from(QUARANTINE_BUCKET).remove([quarantinePath]);
    if (error) console.error("Could not remove the temporary quarantined upload", error.message);
  };
  if (!scannerUrl || !scannerToken) {
    await removeQuarantine();
    return json({ error: "Malware scanning is not configured. The document was not saved." }, 503);
  }

  let parsedScannerUrl: URL;
  try {
    parsedScannerUrl = new URL(scannerUrl);
    if (parsedScannerUrl.protocol !== "https:") throw new Error("HTTPS required");
  } catch {
    await removeQuarantine();
    return json({ error: "The malware scanner endpoint is invalid. The document was not saved." }, 503);
  }

  const { data: quarantined, error: downloadError } = await admin.storage.from(QUARANTINE_BUCKET).download(quarantinePath);
  if (downloadError || !quarantined) {
    await removeQuarantine();
    return json({ error: "The quarantined upload could not be read. Please upload again." }, 422);
  }
  const bytes = new Uint8Array(await quarantined.arrayBuffer());
  if (!bytes.length || bytes.byteLength > MAX_BYTES) {
    await removeQuarantine();
    return json({ error: "The file is empty or exceeds the 10 MB limit." }, 413);
  }

  let scanResult: { status?: string; signature?: string };
  try {
    const response = await fetch(new URL("/scan", parsedScannerUrl), {
      method: "POST",
      headers: { Authorization: "Bearer " + scannerToken, "Content-Type": "application/octet-stream" },
      body: new Blob([bytes]),
      signal: AbortSignal.timeout(45000),
    });
    if (!response.ok) throw new Error("Scanner service rejected the request");
    scanResult = await response.json();
  } catch {
    await removeQuarantine();
    return json({ error: "Malware scanning is temporarily unavailable. The document was not saved; please retry." }, 503);
  }

  if (scanResult.status === "infected") {
    await removeQuarantine();
    return json({ error: "This file failed malware scanning and was rejected. Do not open or share it." }, 422);
  }
  if (scanResult.status !== "clean") {
    await removeQuarantine();
    return json({ error: "The scanner did not return a clean result. The document was not saved." }, 503);
  }

  const { error: publishError } = await admin.storage.from(CLEAN_BUCKET).upload(
    destinationPath,
    new Blob([bytes], { type: input.contentType }),
    { contentType: input.contentType, upsert: false },
  );
  if (publishError) {
    await removeQuarantine();
    return json({ error: "The clean document could not be published to private storage. Please retry." }, 409);
  }

  const digest = await crypto.subtle.digest("SHA-256", bytes);
  const sha256 = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
  const { error: ledgerError } = await admin.from("proofport_document_scans").upsert({
    workspace_id: workspaceId,
    storage_path: destinationPath,
    sha256,
    scan_status: "clean",
    scanner: "ClamAV",
    scanned_at: new Date().toISOString(),
  }, { onConflict: "workspace_id,storage_path" });
  if (ledgerError) {
    const { error: rollbackError } = await admin.storage.from(CLEAN_BUCKET).remove([destinationPath]);
    if (rollbackError) console.error("Could not roll back clean object after scan-ledger failure", rollbackError.message);
    await removeQuarantine();
    return json({ error: "The scan result could not be recorded securely. The document was not approved." }, 503);
  }

  await removeQuarantine();
  return json({ success: true, status: "clean", engine: "ClamAV", sha256 }, 200);
});
