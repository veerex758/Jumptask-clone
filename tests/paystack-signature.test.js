import test from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { verifyPaystackWebhookSignature } from '../src/paystack-signature.js';

const RAW = '{"event":"charge.success","data":{"reference":"PP-test","amount":300000,"currency":"NGN"}}';
const WEBHOOK_SECRET = 'whsec_proofport_test_secret';
const SECRET_KEY = 'sk_test_proofport_secret';
const NOW = 1796990000;

function sign(secret, message) {
  return createHmac('sha512', secret).update(message).digest('hex');
}

test('accepts a current Paystack-Signature v2 header', async () => {
  const signature = sign(WEBHOOK_SECRET, `${NOW}.${RAW}`);
  const header = `t=${NOW},v1=whk_test_key:${signature}`;
  assert.equal(await verifyPaystackWebhookSignature({
    rawBody: RAW, paystackSignature: header, webhookSecret: WEBHOOK_SECRET, nowSeconds: NOW,
  }), true);
});

test('checks every v1 signature for rotated webhook secrets', async () => {
  const valid = sign(WEBHOOK_SECRET, `${NOW}.${RAW}`);
  const header = `t=${NOW},v1=whk_old:${'a'.repeat(128)},v1=whk_new:${valid}`;
  assert.equal(await verifyPaystackWebhookSignature({
    rawBody: RAW, paystackSignature: header, webhookSecret: WEBHOOK_SECRET, nowSeconds: NOW,
  }), true);
});

test('rejects altered payloads, malformed signatures and stale timestamps', async () => {
  const valid = sign(WEBHOOK_SECRET, `${NOW}.${RAW}`);
  assert.equal(await verifyPaystackWebhookSignature({
    rawBody: RAW + ' ', paystackSignature: `t=${NOW},v1=whk_test:${valid}`, webhookSecret: WEBHOOK_SECRET, nowSeconds: NOW,
  }), false);
  assert.equal(await verifyPaystackWebhookSignature({
    rawBody: RAW, paystackSignature: `t=${NOW - 301},v1=whk_test:${valid}`, webhookSecret: WEBHOOK_SECRET, nowSeconds: NOW,
  }), false);
  assert.equal(await verifyPaystackWebhookSignature({
    rawBody: RAW, paystackSignature: `t=${NOW},v1=whk_test:not-a-signature`, webhookSecret: WEBHOOK_SECRET, nowSeconds: NOW,
  }), false);
});

test('supports legacy X-Paystack-Signature only when no current header is present', async () => {
  const legacy = sign(SECRET_KEY, RAW);
  assert.equal(await verifyPaystackWebhookSignature({
    rawBody: RAW, legacySignature: legacy, secretKey: SECRET_KEY, nowSeconds: NOW,
  }), true);
  assert.equal(await verifyPaystackWebhookSignature({
    rawBody: RAW, paystackSignature: 't=bad,v1=bad', legacySignature: legacy,
    webhookSecret: WEBHOOK_SECRET, secretKey: SECRET_KEY, nowSeconds: NOW,
  }), false);
});

test('rejects unsigned webhook requests', async () => {
  assert.equal(await verifyPaystackWebhookSignature({ rawBody: RAW, nowSeconds: NOW }), false);
});
