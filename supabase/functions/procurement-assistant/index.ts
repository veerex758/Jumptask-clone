import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = request.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign in is required" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const openAiKey = Deno.env.get("OPENAI_API_KEY");
  const model = Deno.env.get("OPENAI_MODEL") || "gpt-4o-mini";
  if (!supabaseUrl || !anonKey) return json({ error: "Supabase function configuration is incomplete" }, 503);
  if (!openAiKey) return json({ error: "AI provider is not configured. The built-in guidance mode remains available." }, 503);

  let input: { workspaceId?: string; question?: string };
  try {
    input = await request.json();
  } catch {
    return json({ error: "Request body must be valid JSON" }, 400);
  }
  const workspaceId = String(input.workspaceId || "");
  const question = String(input.question || "").trim().slice(0, 1200);
  if (!/^[0-9a-f-]{36}$/i.test(workspaceId)) return json({ error: "A valid workspace is required" }, 400);
  if (question.length < 3) return json({ error: "Ask a question of at least 3 characters" }, 400);

  const supabase = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userResult, error: userError } = await supabase.auth.getUser();
  const user = userResult?.user;
  if (userError || !user) return json({ error: "Session is invalid or has expired" }, 401);

  const { data: membership, error: membershipError } = await supabase
    .from("workspace_members")
    .select("workspace_id")
    .eq("workspace_id", workspaceId)
    .eq("user_id", user.id)
    .maybeSingle();
  if (membershipError || !membership) return json({ error: "You do not have access to this supplier workspace" }, 403);

  const [profileResult, documentResult, checklistResult] = await Promise.all([
    supabase.from("supplier_profiles").select("business_name,registration_ref,offering,sector,country,location").eq("workspace_id", workspaceId).maybeSingle(),
    supabase.from("documents").select("name,category,issuer,issue_date,expiry_date").eq("workspace_id", workspaceId).limit(100),
    supabase.from("procurement_checklists").select("id,buyer,opportunity,deadline,reviewed_on,source").eq("workspace_id", workspaceId).limit(25),
  ]);
  if (profileResult.error || documentResult.error || checklistResult.error) {
    return json({ error: "Supplier workspace context could not be loaded" }, 500);
  }

  const checklistIds = (checklistResult.data || []).map((item) => item.id);
  let requirements: Array<{ checklist_id: string; label: string }> = [];
  if (checklistIds.length) {
    const { data, error } = await supabase.from("procurement_requirements")
      .select("checklist_id,label").eq("workspace_id", workspaceId).in("checklist_id", checklistIds).limit(200);
    if (error) return json({ error: "Buyer requirements could not be loaded" }, 500);
    requirements = data || [];
  }

  const context = {
    profile: profileResult.data || {},
    documents: documentResult.data || [],
    buyerChecklists: (checklistResult.data || []).map((checklist) => ({
      buyer: checklist.buyer,
      opportunity: checklist.opportunity,
      deadline: checklist.deadline,
      lastChecked: checklist.reviewed_on,
      requirements: requirements.filter((requirement) => requirement.checklist_id === checklist.id).map((requirement) => requirement.label),
    })),
  };

  const systemPrompt = [
    "You are ProofPort's procurement-preparation assistant for suppliers.",
    "Use only the supplied workspace metadata. Do not invent documents, dates, buyer rules, company facts or certifications.",
    "Clearly distinguish a stored document from verified evidence. ProofPort has not authenticated document contents or issuer records.",
    "A suggested category match is not a finding of compliance, legal validity, tender eligibility or buyer acceptance.",
    "Give practical, prioritized actions. When information is missing, ask the supplier to inspect the buyer's original notice or source document.",
    "Do not claim to submit tenders, contact buyers, renew certificates or change records.",
    "Do not repeat sensitive personal data; use business-level details only.",
  ].join(" ");

  try {
    const aiResponse = await fetch("https://api.openai.com/v1/chat/completions", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${openAiKey}` },
      body: JSON.stringify({
        model,
        temperature: 0.2,
        max_tokens: 700,
        messages: [
          { role: "system", content: systemPrompt },
          { role: "user", content: `Workspace context (metadata only):\n${JSON.stringify(context)}\n\nSupplier question: ${question}` },
        ],
      }),
    });
    if (!aiResponse.ok) return json({ error: "The AI provider did not complete the request. Try again or use built-in guidance mode." }, 502);
    const payload = await aiResponse.json();
    const answer = String(payload?.choices?.[0]?.message?.content || "").trim();
    if (!answer) return json({ error: "The assistant returned an empty answer" }, 502);
    return json({ answer, mode: "ai", model });
  } catch {
    return json({ error: "The assistant is temporarily unavailable. Use built-in guidance mode for now." }, 502);
  }
});
