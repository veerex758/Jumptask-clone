import { verifyPaystackWebhookSignature } from "./paystack-signature.ts";
import { isTerminalWebhookStatus, normalizeVerifiedTransaction, retryDelaySeconds } from "../paystack-webhook-recovery/retry.js";

function assertEquals(actual: unknown, expected: unknown): void {
  if (actual !== expected) {
    throw new Error(`Expected ${String(expected)}, received ${String(actual)}`);
  }
}

async function hmacSha512Hex(secret: string, message: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-512" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(message),
  );
  return [...new Uint8Array(signature)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function timestampedHeader(timestamp: number, signature: string): string {
  return `t=${timestamp},v1=${signature}`;
}

Deno.test("accepts a valid current timestamped Paystack signature", async () => {
  const rawBody = JSON.stringify({ event: "charge.success", data: { reference: "pp_test_001" } });
  const secret = "sandbox-webhook-secret";
  const now = 1_800_000_000;
  const signature = await hmacSha512Hex(secret, `${now}.${rawBody}`);
  const valid = await verifyPaystackWebhookSignature({
    rawBody,
    paystackSignature: timestampedHeader(now, signature),
    webhookSecret: secret,
    nowSeconds: now,
  });
  assertEquals(valid, true);
});

Deno.test("rejects a timestamp outside the allowed replay window", async () => {
  const rawBody = '{"event":"charge.success"}';
  const secret = "sandbox-webhook-secret";
  const now = 1_800_000_000;
  const oldTimestamp = now - 301;
  const signature = await hmacSha512Hex(secret, `${oldTimestamp}.${rawBody}`);
  const valid = await verifyPaystackWebhookSignature({
    rawBody,
    paystackSignature: timestampedHeader(oldTimestamp, signature),
    webhookSecret: secret,
    nowSeconds: now,
    toleranceSeconds: 300,
  });
  assertEquals(valid, false);
});

Deno.test("rejects a modified raw body", async () => {
  const secret = "sandbox-webhook-secret";
  const now = 1_800_000_000;
  const original = '{"event":"charge.success"}';
  const signature = await hmacSha512Hex(secret, `${now}.${original}`);
  const valid = await verifyPaystackWebhookSignature({
    rawBody: '{"event":"charge.failed"}',
    paystackSignature: timestampedHeader(now, signature),
    webhookSecret: secret,
    nowSeconds: now,
  });
  assertEquals(valid, false);
});

Deno.test("does not downgrade a timestamped signature when its webhook secret is missing", async () => {
  const rawBody = '{"event":"charge.success"}';
  const legacySecret = "legacy-test-secret";
  const now = 1_800_000_000;
  const legacySignature = await hmacSha512Hex(legacySecret, rawBody);
  const valid = await verifyPaystackWebhookSignature({
    rawBody,
    paystackSignature: timestampedHeader(now, legacySignature),
    legacySignature,
    webhookSecret: "",
    secretKey: legacySecret,
    nowSeconds: now,
  });
  assertEquals(valid, false);
});

Deno.test("accepts the explicitly supported legacy raw-body signature", async () => {
  const rawBody = '{"event":"charge.success"}';
  const secret = "legacy-test-secret";
  const signature = await hmacSha512Hex(secret, rawBody);
  const valid = await verifyPaystackWebhookSignature({
    rawBody,
    legacySignature: signature,
    secretKey: secret,
  });
  assertEquals(valid, true);
});

Deno.test("rejects a legacy signature when it is not a 128-character SHA-512 hex digest", async () => {
  const valid = await verifyPaystackWebhookSignature({
    rawBody: '{"event":"charge.success"}',
    legacySignature: "not-a-signature",
    secretKey: "legacy-test-secret",
  });
  assertEquals(valid, false);
});


Deno.test("webhook retry delay increases with bounded exponential backoff", () => {
  assertEquals(retryDelaySeconds(1), 30);
  assertEquals(retryDelaySeconds(2), 60);
  assertEquals(retryDelaySeconds(3), 120);
  assertEquals(retryDelaySeconds(8), 3600);
  assertEquals(retryDelaySeconds(0), 30);
  assertEquals(retryDelaySeconds("invalid"), 30);
});

Deno.test("only processed, ignored and failed webhook statuses are terminal", () => {
  assertEquals(isTerminalWebhookStatus("processed"), true);
  assertEquals(isTerminalWebhookStatus("ignored"), true);
  assertEquals(isTerminalWebhookStatus("failed"), true);
  assertEquals(isTerminalWebhookStatus("pending"), false);
  assertEquals(isTerminalWebhookStatus("processing"), false);
  assertEquals(isTerminalWebhookStatus("retry"), false);
});

Deno.test("normalizes a verified successful NGN transaction with matching reference", () => {
  const result = normalizeVerifiedTransaction("pp_test_001", {
    status: "success",
    reference: "pp_test_001",
    id: 123456,
    amount: 1490000,
    currency: "NGN",
    customer: { email: "buyer@example.test", customer_code: "CUS_test_001" },
  });
  assertEquals(result?.transactionId, "123456");
  assertEquals(result?.amountMinor, 1490000);
  assertEquals(result?.currency, "NGN");
  assertEquals(result?.customerEmail, "buyer@example.test");
  assertEquals(result?.customerCode, "CUS_test_001");
});

Deno.test("rejects verified transaction reference, status and amount mismatches", () => {
  const base = {
    status: "success",
    reference: "pp_test_001",
    id: 123456,
    amount: 1490000,
    currency: "NGN",
    customer: { email: "buyer@example.test", customer_code: "CUS_test_001" },
  };
  assertEquals(normalizeVerifiedTransaction("different_reference", base), null);
  assertEquals(normalizeVerifiedTransaction("pp_test_001", { ...base, status: "failed" }), null);
  assertEquals(normalizeVerifiedTransaction("pp_test_001", { ...base, amount: 0 }), null);
  assertEquals(normalizeVerifiedTransaction("pp_test_001", { ...base, amount: 1.5 }), null);
  assertEquals(normalizeVerifiedTransaction("pp_test_001", { ...base, currency: "N" }), null);
  assertEquals(normalizeVerifiedTransaction("pp_test_001", {
    ...base, customer: { email: "not-an-email", customer_code: null },
  }), null);
  assertEquals(normalizeVerifiedTransaction("pp_test_001", { ...base, id: -1 }), null);
});
