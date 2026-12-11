import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { verifyPaystackWebhookSignature } from "../../../src/paystack-signature.js";

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

function adminKey(): string {
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}").default || ""; } catch { return ""; }
}

async function sha256(value: string): Promise<string> {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(bytes)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = adminKey();
  const paystackSecret = Deno.env.get("PAYSTACK_SECRET_KEY");
  const webhookSecret = Deno.env.get("PAYSTACK_WEBHOOK_SECRET");
  if (!supabaseUrl || !serviceKey || !paystackSecret) return json({ error: "Webhook processing is not configured" }, 503);

  const rawBody = await request.text();
  if (rawBody.length > 100_000) return json({ error: "Webhook payload is too large" }, 413);
  const validSignature = await verifyPaystackWebhookSignature({
    rawBody,
    paystackSignature: request.headers.get("Paystack-Signature") || "",
    legacySignature: request.headers.get("x-paystack-signature") || "",
    webhookSecret: webhookSecret || "",
    secretKey: paystackSecret,
  });
  if (!validSignature) return json({ error: "Invalid or expired Paystack signature" }, 401);

  let event: any;
  try { event = JSON.parse(rawBody); } catch { return json({ error: "Invalid JSON payload" }, 400); }
  const eventName = String(event?.event || "");
  if (eventName !== "charge.success") return json({ received: true, ignored: true });

  const reference = String(event?.data?.reference || "");
  if (!reference || reference.length > 100) return json({ error: "Missing or invalid transaction reference" }, 400);

  // Verify against Paystack's API even after signature validation; do not trust
  // the webhook amount, email or status as the fulfilment source.
  try {
    const verifyResponse = await fetch(`https://api.paystack.co/transaction/verify/${encodeURIComponent(reference)}`, {
      headers: { Authorization: `Bearer ${paystackSecret}` },
      signal: AbortSignal.timeout(15000),
    });
    const verified = await verifyResponse.json();
    if (!verifyResponse.ok || verified?.status !== true || verified?.data?.status !== "success") {
      return json({ error: "Paystack transaction verification did not confirm a successful charge" }, 422);
    }

    const hash = await sha256(rawBody);
    const transaction = verified.data;
    const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data, error } = await admin.rpc("proofport_finalize_paystack_payment", {
      p_reference: reference,
      p_transaction_id: String(transaction.id),
      p_payload_sha256: hash,
      p_event_name: eventName,
      p_amount_minor: Number(transaction.amount),
      p_currency: String(transaction.currency || "").toUpperCase(),
      p_customer_email: String(transaction.customer?.email || ""),
      p_customer_code: transaction.customer?.customer_code ? String(transaction.customer.customer_code) : null,
    });
    if (error) return json({ error: "Verified payment could not be applied. Paystack may retry this event." }, 500);
    return json({ received: true, result: data });
  } catch {
    return json({ error: "Payment verification service is temporarily unavailable. Paystack may retry this event." }, 502);
  }
});
