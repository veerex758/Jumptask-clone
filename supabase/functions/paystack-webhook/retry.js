/**
 * @param {unknown} attemptCount
 */
export function retryDelaySeconds(attemptCount) {
  const parsed = Number(attemptCount);
  const attempt = Number.isInteger(parsed) && parsed > 0 ? parsed : 1;
  return Math.min(3600, 30 * (2 ** Math.min(attempt - 1, 7)));
}

/**
 * @param {unknown} status
 */
export function isTerminalWebhookStatus(status) {
  return status === "processed" || status === "ignored" || status === "failed";
}

/**
 * Normalise the minimal transaction fields required by the ProofPort finaliser.
 * @param {unknown} reference
 * @param {unknown} transaction
 * @returns {{transactionId: string, amountMinor: number, currency: string, customerEmail: string, customerCode: string | null} | null}
 */
export function normalizeVerifiedTransaction(reference, transaction) {
  if (typeof reference !== "string" || !reference || reference.length > 100) return null;
  if (transaction === null || typeof transaction !== "object") return null;

  const value = /** @type {{status?: unknown, reference?: unknown, id?: unknown, amount?: unknown, currency?: unknown, customer?: {email?: unknown, customer_code?: unknown} | null}} */ (transaction);
  const transactionId = Number(value.id);
  const amountMinor = Number(value.amount);
  const currency = typeof value.currency === "string" ? value.currency.trim().toUpperCase() : "";
  const customerEmail = typeof value.customer?.email === "string" ? value.customer.email.trim() : "";

  if (value.status !== "success"
      || value.reference !== reference
      || !Number.isSafeInteger(transactionId) || transactionId <= 0
      || !Number.isSafeInteger(amountMinor) || amountMinor <= 0
      || !/^[A-Z]{3}$/.test(currency)
      || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(customerEmail)) {
    return null;
  }

  return {
    transactionId: String(transactionId),
    amountMinor,
    currency,
    customerEmail,
    customerCode: typeof value.customer?.customer_code === "string" && value.customer.customer_code.trim()
      ? value.customer.customer_code.trim().slice(0, 100)
      : null,
  };
}
