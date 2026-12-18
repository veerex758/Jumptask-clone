import test from "node:test";
import assert from "node:assert/strict";
import {
  getPaystackCheckoutErrorMessage,
  PAID_CHECKOUT_UNAVAILABLE_MESSAGE,
} from "../src/billing-errors.js";

test("shows a clear message for the intentional checkout safety block", async () => {
  const response = new Response(
    JSON.stringify({
      error: "ProofPort paid checkout is not enabled for this environment. Complete provider setup and sandbox acceptance first.",
    }),
    { status: 503, headers: { "content-type": "application/json" } },
  );

  const message = await getPaystackCheckoutErrorMessage(
    { message: "Edge Function returned a non-2xx status code", context: response },
  );

  assert.equal(message, PAID_CHECKOUT_UNAVAILABLE_MESSAGE);
});

test("does not relabel unrelated provider 503 responses", async () => {
  const response = new Response(
    JSON.stringify({ error: "Paystack is temporarily unavailable." }),
    { status: 503, headers: { "content-type": "application/json" } },
  );

  const message = await getPaystackCheckoutErrorMessage(
    { message: "Edge Function returned a non-2xx status code", context: response },
  );

  assert.equal(message, "Paystack is temporarily unavailable.");
});

test("does not relabel a matching message returned with a different status", async () => {
  const response = new Response(
    JSON.stringify({ error: "Paid checkout is not enabled for this environment." }),
    { status: 500, headers: { "content-type": "application/json" } },
  );

  const message = await getPaystackCheckoutErrorMessage(
    { message: "Edge Function returned a non-2xx status code", context: response },
  );

  assert.equal(message, "Paid checkout is not enabled for this environment.");
});

test("uses a useful fallback when the function supplies no readable error", async () => {
  assert.equal(
    await getPaystackCheckoutErrorMessage(new Error("")),
    "Checkout could not be started. Please try again.",
  );
});
