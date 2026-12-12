import test from "node:test";
import assert from "node:assert/strict";
import { normalizeVerifiedTransaction, retryDelaySeconds } from "../supabase/functions/paystack-webhook/retry.js";

test("normalizes a verified Paystack transaction for the billing finalizer", () => {
  assert.deepEqual(
    normalizeVerifiedTransaction("pp_test_reference", {
      status: "success",
      reference: "pp_test_reference",
      id: 812345,
      amount: 1250000,
      currency: "ngn",
      customer: { email: "billing@example.test", customer_code: "CUS_test" },
    }),
    {
      transactionId: "812345",
      amountMinor: 1250000,
      currency: "NGN",
      customerEmail: "billing@example.test",
      customerCode: "CUS_test",
    },
  );
});

test("rejects a transaction whose provider reference does not match the webhook receipt", () => {
  assert.equal(normalizeVerifiedTransaction("expected", {
    status: "success", reference: "different", id: 1, amount: 100,
    currency: "NGN", customer: { email: "buyer@example.test" },
  }), null);
});

test("rejects non-success provider states so the caller can schedule a retry", () => {
  assert.equal(normalizeVerifiedTransaction("pp_ref", {
    status: "pending", reference: "pp_ref", id: 1, amount: 100,
    currency: "NGN", customer: { email: "buyer@example.test" },
  }), null);
});

test("rejects malformed transaction identifiers, amounts, currencies and customer emails", () => {
  const base = {
    status: "success", reference: "pp_ref", id: 1, amount: 100,
    currency: "NGN", customer: { email: "buyer@example.test" },
  };
  for (const invalid of [
    { ...base, id: Number.MAX_SAFE_INTEGER + 1 },
    { ...base, amount: 0 },
    { ...base, amount: -100 },
    { ...base, currency: "NAIRA" },
    { ...base, customer: { email: "not-an-email" } },
    { ...base, customer: null },
  ]) {
    assert.equal(normalizeVerifiedTransaction("pp_ref", invalid), null);
  }
});

test("normalizes an absent optional Paystack customer code to null", () => {
  const result = normalizeVerifiedTransaction("pp_ref", {
    status: "success", reference: "pp_ref", id: "77", amount: "5000",
    currency: "NGN", customer: { email: "buyer@example.test" },
  });
  assert.equal(result?.customerCode, null);
  assert.equal(result?.transactionId, "77");
  assert.equal(result?.amountMinor, 5000);
});

test("keeps retry backoff bounded for the webhook recovery worker", () => {
  assert.equal(retryDelaySeconds(1), 30);
  assert.equal(retryDelaySeconds(2), 60);
  assert.equal(retryDelaySeconds(8), 3840 > 3600 ? 3600 : 3840);
  assert.equal(retryDelaySeconds(100), 3600);
});
