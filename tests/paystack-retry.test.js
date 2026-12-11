import test from 'node:test';
import assert from 'node:assert/strict';
import { isTerminalWebhookStatus, retryDelaySeconds } from '../supabase/functions/paystack-webhook/retry.js';

test('webhook retry delay grows exponentially and is capped at one hour', () => {
  assert.equal(retryDelaySeconds(1), 30);
  assert.equal(retryDelaySeconds(2), 60);
  assert.equal(retryDelaySeconds(3), 120);
  assert.equal(retryDelaySeconds(8), 3600);
  assert.equal(retryDelaySeconds(99), 3600);
});

test('invalid attempt counts safely use the first retry interval', () => {
  assert.equal(retryDelaySeconds(0), 30);
  assert.equal(retryDelaySeconds(-1), 30);
  assert.equal(retryDelaySeconds('invalid'), 30);
});

test('terminal webhook states are never treated as retryable', () => {
  assert.equal(isTerminalWebhookStatus('processed'), true);
  assert.equal(isTerminalWebhookStatus('ignored'), true);
  assert.equal(isTerminalWebhookStatus('failed'), true);
  assert.equal(isTerminalWebhookStatus('received'), false);
  assert.equal(isTerminalWebhookStatus('retry'), false);
});
