import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const sql = readFileSync(
  new URL("../supabase/operations/schedule_proofport_email_delivery.sql", import.meta.url),
  "utf8",
);

test("email scheduler validates the ProofPort project, key and queue before scheduling", () => {
  assert.match(sql, /v_project_url is distinct from 'https:\/\/cszkhqmdfvhvyxfqpcyv\.supabase\.co'/);
  assert.match(sql, /left\(coalesce\(v_secret_key,''\),10\) <> 'sb_secret_'/);
  assert.match(sql, /to_regprocedure\('public\.proofport_claim_notification_email_deliveries\(integer,integer\)'\)/);
  assert.match(sql, /to_regprocedure\('public\.proofport_begin_notification_email_attempt\(uuid\)'\)/);
  assert.ok(sql.indexOf("v_project_url is distinct from") < sql.indexOf("cron.schedule("));
  assert.ok(sql.indexOf("v_secret_key") < sql.indexOf("cron.schedule("));
});

test("email scheduler is explicitly gated by the operator-controlled Vault enable flag", () => {
  assert.match(sql, /name='proofport_email_delivery_enabled'/);
  assert.match(sql, /decrypted_secret='true'/);
  assert.match(sql, /else null\s+end as request_id/);
});

test("email scheduler runs every five minutes and does not unschedule other workers", () => {
  assert.match(sql, /'proofport-email-notification-delivery',\s+'\*\/5 \* \* \* \*'/);
  assert.match(sql, /where jobname='proofport-email-notification-delivery'/);
  assert.doesNotMatch(sql, /proofport-paystack-webhook-recovery/);
  assert.doesNotMatch(sql, /proofport-expiry-notification-worker/);
});
