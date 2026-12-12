/**
 * Verify Paystack's signed webhook body without parsing or reserializing it.
 * Current signatures use Paystack-Signature (timestamp + raw body, HMAC-SHA512).
 * Older accounts can temporarily use X-Paystack-Signature (raw body HMAC).
 */
function toHex(buffer: ArrayBuffer): string {
  return [...new Uint8Array(buffer)].map((byte) => byte.toString(16).padStart(2, '0')).join('');
}

async function hmacSha512(secret: string, message: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-512' },
    false,
    ['sign'],
  );
  return toHex(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(message)));
}

function constantTimeHexEqual(left: string, right: string): boolean {
  if (typeof left !== 'string' || typeof right !== 'string') return false;
  if (!/^[0-9a-f]{128}$/i.test(left) || !/^[0-9a-f]{128}$/i.test(right)) return false;
  let mismatch = 0;
  for (let index = 0; index < 128; index += 1) {
    mismatch |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return mismatch === 0;
}

export async function verifyPaystackWebhookSignature({
  rawBody,
  paystackSignature,
  legacySignature,
  webhookSecret,
  secretKey,
  nowSeconds = Math.floor(Date.now() / 1000),
  toleranceSeconds = 300,
}: {
  rawBody: string;
  paystackSignature?: string;
  legacySignature?: string;
  webhookSecret?: string;
  secretKey?: string;
  nowSeconds?: number;
  toleranceSeconds?: number;
}): Promise<boolean> {
  if (typeof rawBody !== 'string') return false;

  // The current signing scheme must not silently downgrade to the legacy one.
  if (paystackSignature) {
    if (!webhookSecret) return false;
    const fields = paystackSignature.split(',').map((part) => part.trim());
    const timestampField = fields.find((field) => field.startsWith('t='));
    const timestamp = timestampField ? Number(timestampField.slice(2)) : NaN;
    if (!Number.isSafeInteger(timestamp) || Math.abs(nowSeconds - timestamp) > toleranceSeconds) return false;

    const expected = await hmacSha512(webhookSecret, `${timestamp}.${rawBody}`);
    const signatures = fields
      .filter((field) => field.startsWith('v1='))
      .map((field) => field.slice(3).split(':').at(-1))
      .filter((value): value is string => typeof value === 'string' && /^[0-9a-f]{128}$/i.test(value));
    return signatures.some((signature) => constantTimeHexEqual(expected, signature));
  }

  if (legacySignature) {
    if (!secretKey) return false;
    const expected = await hmacSha512(secretKey, rawBody);
    return constantTimeHexEqual(expected, legacySignature.trim());
  }

  return false;
}
