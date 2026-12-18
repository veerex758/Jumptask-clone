import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const configUrl = new URL("../supabase/config.toml", import.meta.url);
const webhookUrl = new URL("../supabase/functions/paystack-webhook/index.ts", import.meta.url);
const config = await readFile(configUrl, "utf8");
const paystackWebhook = await readFile(webhookUrl, "utf8");

function functionSection(name) {
  const header = `[functions.${name}]`;
  const start = config.indexOf(header);
  if (start < 0) return "";
  const remainder = config.slice(start + header.length);
  const nextSection = remainder.search(/^\s*\[functions\./m);
  return nextSection < 0 ? remainder : remainder.slice(0, nextSection);
}

test("provider webhooks and service workers explicitly disable Supabase platform JWT verification", () => {
  for (const name of ["paystack-webhook", "paystack-webhook-recovery", "proofport-email-delivery", "proofport-scan-document", "proofport-delete-account", "proofport-retention-worker"]) {
    assert.match(
      functionSection(name),
      /^\s*verify_jwt\s*=\s*false\s*$/m,
      `${name} must disable the platform JWT gate and authenticate inside its handler`,
    );
  }
});

test("user-authenticated ProofPort Edge Functions keep the default JWT gate", () => {
  for (const name of ["paystack-initialize", "procurement-assistant", "proofport-manage-members"]) {
    assert.doesNotMatch(
      functionSection(name),
      /^\s*verify_jwt\s*=\s*false\s*$/m,
      `${name} must retain Supabase's default JWT verification`,
    );
  }
});

test("Paystack verifies its provider HMAC before recording the webhook receipt", () => {
  const signatureVerifier = paystackWebhook.indexOf("const validSignature = await verifyPaystackWebhookSignature(");
  const signatureRejection = paystackWebhook.indexOf("if (!validSignature)");
  const receiptWrite = paystackWebhook.indexOf("proofport_record_paystack_webhook_event");

  assert.ok(signatureVerifier >= 0, "Paystack signature verifier must be imported and used");
  assert.ok(signatureRejection > signatureVerifier, "The signature result must be rejected on failure");
  assert.ok(receiptWrite > signatureRejection, "No webhook receipt may be persisted before signature verification");
});
