import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { notificationEmailRetryDelaySeconds } from "./retry.js";
import { isValidEmailAddress, sanitizeEmailSubject } from "../../../src/email-utils.js";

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
  for (let i = 0; i < a.length; i += 1) mismatch |= a[i] ^ b[i];
  return mismatch === 0;
}

  const safeTitle = sanitizeEmailSubject(title, "Your ProofPort workspace has an update.");
  const safeTitle = title.replace(/[\r\n\t]+/g, " ").trim().slice(0, 160);
  const safeMessage = message.replace(/[\r\n]+/g, "\n").trim().slice(0, 3000);
  return [
    safeTitle || "Your ProofPort workspace has an update.",
    "",
    safeMessage || "Open ProofPort to review this workspace notification.",
    "",
    "ProofPort sends this message because email notifications are enabled for your workspace.",
    "To stop these messages, update Notification preferences in ProofPort.",
  ].join("\n");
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
  const resendApiKey = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("PROOFPORT_EMAIL_FROM");
  if (!supabaseUrl || !resendApiKey || !from) {
    return json({ error: "Resend email delivery is not configured" }, 503);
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
  const { data: claimed, error: claimError } = await admin.rpc("proofport_claim_notification_email_deliveries", {
    p_limit: limit,
    p_lease_seconds: 180,
  });
  if (claimError) return json({ error: "Due ProofPort email notifications could not be claimed safely" }, 503);

  const summary = { claimed: Array.isArray(claimed) ? claimed.length : 0, sent: 0, retried: 0, deadLettered: 0, suppressed: 0 };
  for (const item of Array.isArray(claimed) ? claimed : []) {
    const subject = sanitizeEmailSubject(item.title || "Workspace update");
    const subject = String(item.title || "Workspace update").replace(/[\\r\\n]+/g, " ").slice(0, 160);
    if (!deliveryId) {
      summary.retried += 1;
      continue;
    }

    const { data: permit, error: permitError } = await admin.rpc("proofport_begin_notification_email_attempt", {
      p_delivery_id: deliveryId,
    });
    if (permitError || !permit?.allowed) {
      if (permit?.status === "failed") summary.deadLettered += 1;
      else if (permit?.status === "suppressed") summary.suppressed += 1;
      else summary.retried += 1;
      continue;
    }

    if (!isValidEmailAddress(recipient)) {
      const { data: retry, error: retryError } = await admin.rpc("proofport_mark_notification_email_retry", {
        p_delivery_id: deliveryId,
        p_error: "The current ProofPort account email address is invalid",
        p_retry_after_seconds: notificationEmailRetryDelaySeconds(Number(item.attempt_count || 1)),
      });
      if (retryError) summary.retried += 1;
      else if (retry?.status === "failed") summary.deadLettered += 1;
      else summary.retried += 1;
      continue;
    }

    try {
      const response = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${resendApiKey}`,
          "Content-Type": "application/json",
          "Idempotency-Key": `proofport-notification-${deliveryId}`,
        },
        body: JSON.stringify({
          from,
          to: [recipient],
          subject: `[ProofPort] ${subject}`.slice(0, 180),
          text: textBody(subject, String(item.message || "")),
        }),
        signal: AbortSignal.timeout(15000),
      });
      const result = await response.json().catch(() => ({}));
      if (!response.ok || typeof result?.id !== "string") {
        const status = response.status;
        const safeError = status === 429 || status >= 500
          ? "Resend is temporarily unavailable or rate-limited"
          : "Resend rejected the email request; check the sender domain and recipient configuration";
        const { data: retry, error: retryError } = await admin.rpc("proofport_mark_notification_email_retry", {
          p_delivery_id: deliveryId,
          p_error: safeError,
          p_retry_after_seconds: notificationEmailRetryDelaySeconds(Number(item.attempt_count || 1)),
        });
        if (retryError) summary.retried += 1;
        else if (retry?.status === "failed") summary.deadLettered += 1;
        else summary.retried += 1;
        continue;
      }

      const { error: markError } = await admin.rpc("proofport_mark_notification_email_sent", {
        p_delivery_id: deliveryId,
        p_provider_message_id: result.id,
      });
      if (markError) {
        // The deterministic Resend idempotency key makes a retry safe if the provider
        // accepted the send but this database acknowledgement failed.
        summary.retried += 1;
      } else {
        summary.sent += 1;
      }
    } catch {
      const { data: retry, error: retryError } = await admin.rpc("proofport_mark_notification_email_retry", {
        p_delivery_id: deliveryId,
        p_error: "Resend request timed out or could not be reached",
        p_retry_after_seconds: notificationEmailRetryDelaySeconds(Number(item.attempt_count || 1)),
      });
      if (retryError) summary.retried += 1;
      else if (retry?.status === "failed") summary.deadLettered += 1;
      else summary.retried += 1;
    }
  }

  return json({ success: true, ...summary });
});
