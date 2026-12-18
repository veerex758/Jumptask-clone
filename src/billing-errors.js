export const PAID_CHECKOUT_UNAVAILABLE_MESSAGE =
  "Paid checkout is temporarily unavailable while payment verification is being completed.";

const CHECKOUT_DISABLED_RESPONSE = /paid checkout is not enabled for this environment/i;

/**
 * Converts the intentional server-side checkout safety block into a clear
 * customer-facing message without masking unrelated provider or network errors.
 */
export async function getPaystackCheckoutErrorMessage(error, data) {
  const context = error?.context;
  const status = Number(context?.status ?? error?.status);
  let payload = data && typeof data === "object" ? data : null;

  if (!payload && context && typeof context.clone === "function") {
    try {
      payload = await context.clone().json();
    } catch {
      // Keep the original error message when the response body is not JSON.
    }
  }

  const message =
    (typeof payload?.error === "string" && payload.error) ||
    (typeof payload?.message === "string" && payload.message) ||
    (typeof error?.message === "string" && error.message) ||
    "";

  if (status === 503 && CHECKOUT_DISABLED_RESPONSE.test(message)) {
    return PAID_CHECKOUT_UNAVAILABLE_MESSAGE;
  }

  return message || "Checkout could not be started. Please try again.";
}
