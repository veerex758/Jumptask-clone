import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isBillingCheckoutEnabled } from "../../../src/billing-gate.js";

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

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = request.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign in is required" }, 401);

  // Owner-approved prices are not sufficient by themselves: enable only after provider setup and sandbox acceptance.
  if (!isBillingCheckoutEnabled(Deno.env.get("PROOFPORT_BILLING_CHECKOUT_ENABLED"))) {
    return json({ error: "ProofPort paid checkout is not enabled for this environment. Complete provider setup and sandbox acceptance first." }, 503);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const publishableKey = keyFromBundle("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const serviceKey = adminKey();
  const paystackSecret = Deno.env.get("PAYSTACK_SECRET_KEY");
  const paymentMode = (Deno.env.get("PAYSTACK_MODE") || "test").toLowerCase();

  if (!supabaseUrl || !publishableKey || !serviceKey) return json({ error: "Supabase function configuration is incomplete" }, 503);
  if (!paystackSecret) return json({ error: "Paystack is not configured. Add PAYSTACK_SECRET_KEY to Supabase Function secrets." }, 503);
  if (paymentMode !== "test" && paymentMode !== "live") return json({ error: "PAYSTACK_MODE must be test or live" }, 503);
  if (paymentMode === "test" && !paystackSecret.startsWith("sk_test_")) return json({ error: "Test mode only accepts a Paystack test secret key." }, 503);
  if (paymentMode === "live" && !paystackSecret.startsWith("sk_live_")) return json({ error: "Live mode requires a Paystack live secret key." }, 503);

  let input: { workspaceId?: string; planKey?: string };
  try { input = await request.json(); } catch { return json({ error: "Request body must be valid JSON" }, 400); }
  const workspaceId = String(input.workspaceId || "");
  const planKey = String(input.planKey || "");
  if (!/^[0-9a-f-]{36}$/i.test(workspaceId)) return json({ error: "A valid supplier workspace is required" }, 400);
  if (!["supplier","team","consultant"].includes(planKey)) return json({ error: "Choose a valid ProofPort plan" }, 400);

  const userClient = createClient(supabaseUrl, publishableKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authResult, error: authError } = await userClient.auth.getUser();
  const user = authResult?.user;
  if (authError || !user?.email || !user.email_confirmed_at) {
    return json({ error: "A confirmed account email is required to start checkout" }, 401);
  }

  const { data: membership, error: membershipError } = await userClient
    .from("workspace_members").select("role")
    .eq("workspace_id", workspaceId).eq("user_id", user.id).maybeSingle();
  if (membershipError || !membership || !["owner","admin"].includes(membership.role)) {
    return json({ error: "Only a supplier workspace owner or admin can manage billing" }, 403);
  }

  const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: plan, error: planError } = await admin.from("proofport_plan_catalog")
    .select("plan_key,display_name,amount_minor,currency,billing_period_days,is_active")
    .eq("plan_key", planKey).maybeSingle();
  if (planError) return json({ error: "The plan catalogue could not be loaded" }, 500);
  if (!plan || !plan.is_active || !Number.isSafeInteger(Number(plan.amount_minor)) || Number(plan.amount_minor) <= 0) {
    return json({ error: "This paid plan is not available yet. An approved price must be configured first." }, 409);
  }
  if (plan.currency !== "NGN") return json({ error: "Only NGN plan prices are enabled for this launch." }, 409);

  const reference = `PP-${crypto.randomUUID()}`;
  const { data: attempt, error: attemptError } = await admin.from("proofport_payment_attempts")
    .insert({
      workspace_id: workspaceId,
      created_by: user.id,
      provider: "paystack",
      reference,
      plan_key: planKey,
      amount_minor: Number(plan.amount_minor),
      currency: plan.currency,
      customer_email: user.email,
      status: "pending",
    })
    .select("id,reference,amount_minor,currency")
    .single();
  if (attemptError || !attempt) return json({ error: "Could not create a secure checkout attempt" }, 500);

  const callbackUrl = Deno.env.get("PAYSTACK_CALLBACK_URL");
  const payload: Record<string, unknown> = {
    email: user.email,
    amount: String(attempt.amount_minor),
    currency: attempt.currency,
    reference: attempt.reference,
    metadata: { proofport: true, workspace_id: workspaceId, plan_key: planKey, attempt_id: attempt.id },
  };
  if (callbackUrl) payload.callback_url = callbackUrl;

  try {
    const response = await fetch("https://api.paystack.co/transaction/initialize", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${paystackSecret}` },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(15000),
    });
    const result = await response.json();
    if (!response.ok || result?.status !== true || typeof result?.data?.authorization_url !== "string") {
      await admin.from("proofport_payment_attempts").update({ status: "failed", error_code: "paystack_initialize_failed", updated_at: new Date().toISOString() }).eq("id", attempt.id);
      return json({ error: "Paystack could not initialize checkout. No payment was taken." }, 502);
    }
    const authorizationUrl = new URL(result.data.authorization_url);
    if (authorizationUrl.protocol !== "https:" || authorizationUrl.hostname !== "checkout.paystack.com") {
      await admin.from("proofport_payment_attempts").update({ status: "failed", error_code: "invalid_checkout_url", updated_at: new Date().toISOString() }).eq("id", attempt.id);
      return json({ error: "Paystack returned an unexpected checkout URL" }, 502);
    }
    return json({ authorization_url: authorizationUrl.toString(), reference: attempt.reference, amount_minor: attempt.amount_minor, currency: attempt.currency, mode: paymentMode });
  } catch {
    await admin.from("proofport_payment_attempts").update({ status: "failed", error_code: "paystack_network_error", updated_at: new Date().toISOString() }).eq("id", attempt.id);
    return json({ error: "Paystack could not be reached. No payment was taken." }, 502);
  }
});
