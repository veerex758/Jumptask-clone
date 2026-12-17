import test from "node:test";
import assert from "node:assert/strict";
import { isBillingCheckoutEnabled } from "../src/billing-gate.js";

test("paid checkout is disabled when the owner approval flag is missing", () => {
  assert.equal(isBillingCheckoutEnabled(undefined), false);
  assert.equal(isBillingCheckoutEnabled(null), false);
  assert.equal(isBillingCheckoutEnabled(""), false);
});

test("only an explicit true value enables paid checkout", () => {
  assert.equal(isBillingCheckoutEnabled("true"), true);
  assert.equal(isBillingCheckoutEnabled(" TRUE "), true);
  assert.equal(isBillingCheckoutEnabled("false"), false);
  assert.equal(isBillingCheckoutEnabled("1"), false);
  assert.equal(isBillingCheckoutEnabled("yes"), false);
});
