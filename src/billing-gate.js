/**
 * Fail-closed switch for ProofPort paid checkout.
 * The flag must be explicitly enabled after the owner approves the plan prices
 * and payment-provider configuration. Missing/ambiguous values stay disabled.
 */
export function isBillingCheckoutEnabled(value) {
  return typeof value === "string" && value.trim().toLowerCase() === "true";
}
