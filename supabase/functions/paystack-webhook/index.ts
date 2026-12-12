import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { verifyPaystackWebhookSignature } from "./paystack-signature.ts";
import { isTerminalWebhookStatus, normalizeVerifiedTransaction, retryDelaySeconds } from "./retry.js";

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

async function markTerminal(
  admin: any,
  payloadHash: string,
  status: "ignored" | "failed",
  detail: string,
) {
  const { error } = await admin.from("proofport_webhook_events").update({
    status,
    processing_detail: detail.slice(0, 1000),
    last_error: status === "failed" ? detail.slice(0, 1000) : null,
    retry_after: null,
    processed_at: new Date().toISOString(),
  }).eq("payload_sha256", payloadHash);
  if (error) throw new Error("Could not persist the terminal webhook outcome");
}

async function retryOrDeadLetter(
  admin: any,
  payloadHash: string,
  attemptCount: number,
  safeReason: string,
) {
  const delay = retryDelaySeconds(attemptCount);
  const { data, error } = await admin.rpc("proofport_mark_paystack_webhook_retry", {
    p_payload_sha256: payloadHash,
    p_error: safeReason,
    p_retry_after_seconds: delay,
  });
  if (error || !data?.status) {
    return json({ error: "The webhook receipt is saved but its retry state could not be updated." }, 503);
  }
  if (isTerminalWebhookStatus(String(data.status))) {
    return json({ received: true, dead_letter: data.status === "failed", status: data.status }, 200);
  }
  // A non-2xx response asks Paystack to redeliver. The receipt is already durable.
  return json({ error: "Payment verification is temporarily unavailable. Paystack may retry this event." }, 502);
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = adminKey();
  const paystackSecret = Deno.env.get("PAYSTACK_SECRET_KEY");
  const webhookSecret = Deno.env.get("PAYSTACK_WEBHOOK_SECRET");
  if (!supabaseUrl || !serviceKey || !paystackSecret) {
    return json({ error: "Webhook processing is not configured" }, 503);
  }

  const rawBody = await request.text();
  if (new TextEncoder().encode(rawBody).byteLength > 100_000) return json({ error: "Webhook payload is too large" }, 413);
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
  const eventName = String(event?.event || "unknown").slice(0, 100);
  const rawReference = event?.data?.reference;
  const reference = typeof rawReference === "string" && rawReference.length <= 100 ? rawReference : null;
  const payloadHash = await sha256(rawBody);
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Persist a signed, minimal receipt before making any provider API call.
  // Raw payloads (which may include payment/authorization details) are not stored.
  const { data: receipt, error: receiptError } = await admin.rpc("proofport_record_paystack_webhook_event", {
    p_payload_sha256: payloadHash,
    p_event_name: eventName,
    p_reference: reference,
  });
  if (receiptError || !receipt?.status) {
    return json({ error: "The signed webhook could not be durably recorded. Paystack may retry." }, 503);
  }
  if (isTerminalWebhookStatus(String(receipt.status))) {
    return json({ received: true, duplicate: receipt.status === "processed", status: receipt.status });
  }
  if (receipt.status === "processing") {
    return json({ received: true, duplicate: true, status: "processing" }, 202);
  }
  if (eventName !== "charge.success") {
    return json({ received: true, ignored: true, status: "ignored" });
  }
  if (!reference) {
    try {
      await markTerminal(admin, payloadHash, "failed", "Missing or invalid transaction reference");
      return json({ received: true, status: "failed" });
    } catch {
      return json({ error: "The malformed signed event was recorded but could not be closed." }, 503);
    }
  }

  const { data: claimed, error: claimError } = await admin.rpc("proofport_claim_paystack_webhook_events", {
    p_payload_sha256: payloadHash,
    p_limit: 1,
    p_lease_seconds: 180,
    p_count_attempt: false,
  });
  if (claimError) return json({ error: "The signed payment receipt could not be claimed safely." }, 503);
  if (!Array.isArray(claimed) || claimed.length !== 1) {
    return json({ received: true, duplicate: true, status: "processing" }, 202);
  }

  try {
    const verifyResponse = await fetch(
      `https://api.paystack.co/transaction/verify/${encodeURIComponent(reference)}`,
      {
        headers: { Authorization: `Bearer ${paystackSecret}` },
        signal: AbortSignal.timeout(15000),
      },
    );
    const verified = await verifyResponse.json();
    if (!verifyResponse.ok || verified?.status !== true || !verified?.data) {
      return await retryOrDeadLetter(admin, payloadHash, Number(receipt.attempt_count || 1),
        "Paystack transaction verification could not be completed");
    }
    const transaction = verified.data;
    if (transaction.status !== "success") {
      return await retryOrDeadLetter(admin, payloadHash, Number(receipt.attempt_count || 1),
        "Paystack has not yet confirmed a successful transaction");
    }
    const verifiedPayment = normalizeVerifiedTransaction(reference, transaction);
    if (!verifiedPayment) {
      await markTerminal(admin, payloadHash, "failed", "Verified transaction is missing required or matching payment fields");
      return json({ received: true, status: "failed" });
    }

    const { data, error } = await admin.rpc("proofport_finalize_paystack_payment", {
      p_reference: reference,
      p_transaction_id: verifiedPayment.transactionId,
      p_payload_sha256: payloadHash,
      p_event_name: eventName,
      p_amount_minor: verifiedPayment.amountMinor,
      p_currency: verifiedPayment.currency,
      p_customer_email: verifiedPayment.customerEmail,
      p_customer_code: verifiedPayment.customerCode,
    });
    if (error) {
      return await retryOrDeadLetter(admin, payloadHash, Number(receipt.attempt_count || 1),
        "Verified payment could not be applied to the ProofPort ledger");
    }
    return json({ received: true, result: data });
  } catch {
    return await retryOrDeadLetter(admin, payloadHash, Number(receipt.attempt_count || 1),
      "Paystack verification service is temporarily unavailable");
  }
});
