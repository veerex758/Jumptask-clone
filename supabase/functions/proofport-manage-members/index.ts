import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
}

function keyFromBundle(name: string, legacyName: string): string {
  const legacy = Deno.env.get(legacyName);
  if (legacy) return legacy;
  try { return JSON.parse(Deno.env.get(name) || "{}").default || ""; } catch { return ""; }
}

function adminKey(): string {
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}").default || ""; } catch { return ""; }
}

function validUuid(value: unknown): value is string {
  return typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

function validRole(value: unknown): value is "admin" | "member" | "viewer" {
  return value === "admin" || value === "member" || value === "viewer";
}

async function findAuthUserByEmail(admin: any, email: string) {
  for (let page = 1; page <= 20; page += 1) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 1000 });
    if (error) throw new Error("Could not check whether this email already has an account.");
    const users = data.users || [];
    const match = users.find((item: { email?: string | null }) => String(item.email || "").toLowerCase() === email);
    if (match) return match;
    if (users.length < 1000) return null;
  }
  throw new Error("The user directory is too large to check safely. Ask the person to sign up first, then add them by email.");
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const authorization = request.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign in is required" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const publishableKey = keyFromBundle("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const serviceKey = adminKey();
  if (!supabaseUrl || !publishableKey || !serviceKey) return json({ error: "Workspace membership service is not configured" }, 503);

  let input: { workspaceId?: string; action?: string; email?: string; role?: string; userId?: string };
  try {
    const raw = await request.text();
    if (raw.length > 8000) return json({ error: "Request is too large" }, 413);
    input = JSON.parse(raw);
  } catch {
    return json({ error: "Request body must be valid JSON" }, 400);
  }
  if (!validUuid(input.workspaceId)) return json({ error: "A valid workspace is required" }, 400);
  if (!["list", "invite", "update_role", "remove"].includes(String(input.action))) return json({ error: "Unsupported membership action" }, 400);

  const userClient = createClient(supabaseUrl, publishableKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  const actor = authData?.user;
  if (authError || !actor) return json({ error: "Your sign-in session is invalid or expired" }, 401);

  const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const [{ data: workspace, error: workspaceError }, { data: actorMembership, error: actorError }] = await Promise.all([
    admin.from("workspaces").select("id,owner_id,name").eq("id", input.workspaceId).maybeSingle(),
    admin.from("workspace_members").select("role").eq("workspace_id", input.workspaceId).eq("user_id", actor.id).maybeSingle(),
  ]);
  if (workspaceError || actorError) return json({ error: "Workspace membership could not be checked" }, 500);
  if (!workspace || !actorMembership || !["owner", "admin"].includes(actorMembership.role)) {
    return json({ error: "Only workspace owners and admins can manage team membership" }, 403);
  }
  const actorRole = actorMembership.role;

  if (input.action === "list") {
    const { data: members, error } = await admin.from("workspace_members")
      .select("user_id,role,created_at").eq("workspace_id", input.workspaceId).order("created_at", { ascending: true });
    if (error) return json({ error: "Workspace members could not be loaded" }, 500);
    const ids = (members || []).map((member) => member.user_id);
    const { data: profiles, error: profileError } = ids.length
      ? await admin.from("profiles").select("id,email,display_name").in("id", ids)
      : { data: [], error: null };
    if (profileError) return json({ error: "Member profile details could not be loaded" }, 500);
    const profileMap = new Map((profiles || []).map((profile) => [profile.id, profile]));
    return json({ members: (members || []).map((member) => ({
      user_id: member.user_id, role: member.role, created_at: member.created_at,
      email: profileMap.get(member.user_id)?.email || "",
      display_name: profileMap.get(member.user_id)?.display_name || "",
      is_owner: member.user_id === workspace.owner_id,
    })) });
  }

  if (input.action === "invite") {
    const email = String(input.email || "").trim().toLowerCase();
    const requestedRole = input.role || "member";
    if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return json({ error: "Enter a valid email address" }, 400);
    if (!validRole(requestedRole)) return json({ error: "Choose admin, member or viewer" }, 400);
    if (requestedRole === "admin" && actorRole !== "owner") return json({ error: "Only the workspace owner can appoint another admin" }, 403);

    let target;
    try { target = await findAuthUserByEmail(admin, email); }
    catch (error) { return json({ error: error instanceof Error ? error.message : "Could not check the existing ProofPort account directory." }, 503); }
    let invitationSent = false;
    if (!target) {
      const redirectTo = Deno.env.get("PROOFPORT_INVITE_REDIRECT_URL");
      const options: { data: Record<string, string>; redirectTo?: string } = { data: { full_name: email.split("@")[0].slice(0, 100) } };
      if (redirectTo) options.redirectTo = redirectTo;
      const { data, error } = await admin.auth.admin.inviteUserByEmail(email, options);
      if (error || !data.user) return json({ error: "Supabase could not send the invitation. Check Auth email/SMTP and redirect URL settings, then retry." }, 502);
      target = data.user;
      invitationSent = true;
    }
    if (target.id === workspace.owner_id) return json({ error: "The workspace owner already has full ownership access" }, 409);
    const { data: existing } = await admin.from("workspace_members").select("role")
      .eq("workspace_id", input.workspaceId).eq("user_id", target.id).maybeSingle();
    if (existing) return json({ error: "This person is already a workspace member", role: existing.role }, 409);
    const { error: addError } = await admin.from("workspace_members").insert({
      workspace_id: input.workspaceId, user_id: target.id, role: requestedRole,
    });
    if (addError) return json({ error: "The invitation was created but workspace access could not be attached. Contact support before inviting again." }, 500);
    return json({
      success: true, invitation_sent: invitationSent,
      member: { user_id: target.id, email, role: requestedRole },
      message: invitationSent ? "Invitation sent and workspace access reserved." : "Existing account added to this workspace.",
    }, 201);
  }

  if (!validUuid(input.userId)) return json({ error: "A valid member user ID is required" }, 400);
  if (input.userId === workspace.owner_id) return json({ error: "The workspace owner cannot be modified or removed" }, 403);
  if (input.userId === actor.id) return json({ error: "You cannot change or remove your own membership here" }, 409);
  const { data: targetMembership, error: targetError } = await admin.from("workspace_members")
    .select("role").eq("workspace_id", input.workspaceId).eq("user_id", input.userId).maybeSingle();
  if (targetError) return json({ error: "The selected member could not be checked" }, 500);
  if (!targetMembership) return json({ error: "This user is not a workspace member" }, 404);
  if (targetMembership.role === "owner") return json({ error: "The workspace owner cannot be changed or removed" }, 403);
  if (actorRole === "admin" && targetMembership.role === "admin") return json({ error: "An admin cannot modify another admin" }, 403);

  if (input.action === "update_role") {
    const requestedRole = input.role;
    if (!validRole(requestedRole)) return json({ error: "Choose admin, member or viewer" }, 400);
    if (requestedRole === "admin" && actorRole !== "owner") return json({ error: "Only the workspace owner can appoint admins" }, 403);
    const { error } = await admin.from("workspace_members").update({ role: requestedRole })
      .eq("workspace_id", input.workspaceId).eq("user_id", input.userId);
    if (error) return json({ error: "Member role could not be updated" }, 500);
    return json({ success: true, user_id: input.userId, role: requestedRole });
  }

  const { error: removeError } = await admin.from("workspace_members").delete()
    .eq("workspace_id", input.workspaceId).eq("user_id", input.userId);
  if (removeError) return json({ error: "Workspace access could not be removed" }, 500);
  return json({ success: true, removed_user_id: input.userId });
});
