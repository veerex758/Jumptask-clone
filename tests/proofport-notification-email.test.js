import test from "node:test";
import assert from "node:assert/strict";
import { notificationEmailRetryDelaySeconds } from "../supabase/functions/proofport-email-delivery/retry.js";

test("notification email retries use capped exponential backoff", () => {
  assert.equal(notificationEmailRetryDelaySeconds(1), 30);
  assert.equal(notificationEmailRetryDelaySeconds(2), 60);
  assert.equal(notificationEmailRetryDelaySeconds(3), 120);
  assert.equal(notificationEmailRetryDelaySeconds(8), 3600);
  assert.equal(notificationEmailRetryDelaySeconds(100), 3600);
});

test("notification email retry delay handles invalid attempts safely", () => {
  assert.equal(notificationEmailRetryDelaySeconds(0), 30);
  assert.equal(notificationEmailRetryDelaySeconds(-10), 30);
  assert.equal(notificationEmailRetryDelaySeconds("bad"), 30);
});
