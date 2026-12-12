import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { normalizeVerifiedTransaction, retryDelaySeconds } from "../paystack-webhook/retry.js";

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

function adminKey(): string {
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}").default || ""; } catch { return ""; }
}

function constantTimeEqual(left: string, right: string): boolean {
  const a = new TextEncoder().encode(left);
  const b = new TextEncoder().encode(right);
  if (a.length !== b.length) return false;
  let mismatch = 0;
  for (let index = 0; index < a.length; index += 1) mismatch |= a[index] ^ b[index];
  return mismatch === 0;
}

async function setTerminal(admin: any, payloadHash: string, status: "failed" | "ignored", reason: string) {
  const { error } = await admin.from("proofport_webhook_events").update({
    status,
    processing_detail: reason.slice(0, 1000),
    last_error: status === "failed" ? reason.slice(0, 1000) : null,
    retry_after: null,
    processed_at: new Date().toISOString(),
  }).eq("provider", "paystack").eq("payload_sha256", payloadHash);
  if (error) throw new Error("Could not persist the terminal Paystack recovery result");
}

async function setRetry(admin: any, payloadHash: string, attemptCount: number, reason: string) {
  const { data, error } = await admin.rpc("proofport_mark_paystack_webhook_retry", {
    p_payload_sha256: payloadHash,
    p_error: reason.slice(0, 1000),
    p_retry_after_seconds: retryDelaySeconds(attemptCount),
  });
  if (error || !data?.status) throw new Error("Could not persist the Paystack recovery retry state");
  return String(data.status);
}

async function verifyAndFinalize(admin: any, paystackSecret: string, item: any) {
  if (item.event_name !== "charge.success" || !item.reference) {
    await setTerminal(admin, item.payload_sha256, "failed", "Recovery receipt is missing a supported payment event or reference");
    return "failed";
  }

  try {
    const response = await fetch(
      `https://api.paystack.co/transaction/verify/${encodeURIComponent(String(item.reference))}`,
      {
        headers: { Authorization: `Bearer ${paystackSecret}` },
        signal: AbortSignal.timeout(15000),
      },
    );
    const verified = await response.json();
    if (!response.ok || verified?.status !== true || !verified?.data) {
      return await setRetry(admin, item.payload_sha256, Number(item.attempt_count || 1),
        "Paystack verification is temporarily unavailable during scheduled recovery");
    }

    const transaction = normalizeVerifiedTransaction(item.reference, verified.data);
    if (!transaction) {
      if (verified.data?.status !== "success") {
        return await setRetry(admin, item.payload_sha256, Number(item.attempt_count || 1),
          "Paystack has not confirmed a successful transaction during scheduled recovery");
      }
      await setTerminal(admin, item.payload_sha256, "failed",
        "Verified Paystack transaction did not match the stored receipt fields");
      return "failed";
    }

    const { data, error } = await admin.rpc("proofport_finalize_paystack_payment", {
      p_reference: String(item.reference),
      p_transaction_id: transaction.transactionId,
      p_payload_sha256: item.payload_sha256,
      p_event_name: item.event_name,
      p_amount_minor: transaction.amountMinor,
      p_currency: transaction.currency,
      p_customer_email: transaction.customerEmail,
      p_customer_code: transaction.customerCode,
    });
    if (error) {
      return await setRetry(admin, item.payload_sha256, Number(item.attempt_count || 1),
        "Verified payment could not be applied to the ProofPort ledger during recovery");
    }
    if (data?.success) return "processed";
    if (data?.reason === "transaction_mismatch") return "failed";
    return "ignored";
  } catch {
    return await setRetry(admin, item.payload_sha256, Number(item.attempt_count || 1),
      "Paystack verification service is temporarily unavailable during scheduled recovery");
  }
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const serviceKey = adminKey();
  const authorization = request.headers.get("Authorization") || "";
  const suppliedKey = request.headers.get("apikey") || (authorization.toLowerCase().startsWith("bearer ") ? authorization.slice(7).trim() : authorization.trim());
  if (!serviceKey || !constantTimeEqual(suppliedKey, serviceKey)) {
    return json({ error: "Service-role authorization is required" }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const paystackSecret = Deno.env.get("PAYSTACK_SECRET_KEY");
  if (!supabaseUrl || !paystackSecret) {
    return json({ error: "Paystack recovery is not configured" }, 503);
  }

  let limit = 25;
  try {
    const raw = await request.text();
    if (raw.length > 4000) return json({ error: "Request body is too large" }, 413);
    if (raw.trim()) {
      const input = JSON.parse(raw);
      if (input?.limit !== undefined) limit = Number(input.limit);
    }
  } catch {
    return json({ error: "Request body must be valid JSON" }, 400);
  }
  if (!Number.isSafeInteger(limit)) return json({ error: "Batch limit must be an integer" }, 400);
  limit = Math.max(1, Math.min(100, limit));

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: claimed, error: claimError } = await admin.rpc("proofport_claim_paystack_webhook_events", {
    p_payload_sha256: null,
    p_limit: limit,
    p_lease_seconds: 180,
    p_count_attempt: true,
  });
  if (claimError) return json({ error: "Due Paystack receipts could not be claimed safely" }, 503);

  const summary = { claimed: Array.isArray(claimed) ? claimed.length : 0, processed: 0, retried: 0, deadLettered: 0, ignored: 0 };
  for (const item of Array.isArray(claimed) ? claimed : []) {
    try {
      const status = await verifyAndFinalize(admin, paystackSecret, item);
      if (status === "processed") summary.processed += 1;
      else if (status === "retry") summary.retried += 1;
      else if (status === "failed") summary.deadLettered += 1;
      else summary.ignored += 1;
    } catch {
      // If a state update fails, the lease expires and another scheduled run can recover the receipt.
      summary.retried += 1;
    }
  }
  return json({ success: true, ...summary });
});
