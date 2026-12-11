export function retryDelaySeconds(attemptCount) {
  const parsed = Number(attemptCount);
  const attempt = Number.isInteger(parsed) && parsed > 0 ? parsed : 1;
  return Math.min(3600, 30 * (2 ** Math.min(attempt - 1, 7)));
}

export function isTerminalWebhookStatus(status) {
  return status === "processed" || status === "ignored" || status === "failed";
}
