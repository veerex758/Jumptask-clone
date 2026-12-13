import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const schedulerSql = readFileSync(
  new URL("../supabase/operations/schedule_proofport_workers.sql", import.meta.url),
  "utf8",
);

const position = (source) => {
  const index = schedulerSql.indexOf(source);
  assert.notEqual(index, -1, `Expected scheduler SQL to contain: ${source}`);
  return index;
};

test("scheduler validates the exact ProofPort project and Secret API key before installing pg_net", () => {
  const projectGuard = position("v_project_url is distinct from 'https://cszkhqmdfvhvyxfqpcyv.supabase.co'");
  const keyGuard = position("left(coalesce(v_secret_key,''),10) <> 'sb_secret_'");
  const extensionInstall = position("create extension if not exists pg_net with schema extensions");

  assert.ok(projectGuard < extensionInstall, "project guard must run before extension installation");
  assert.ok(keyGuard < extensionInstall, "Secret API key guard must run before extension installation");
  assert.ok(
    position("select decrypted_secret into v_project_url") < extensionInstall,
    "Vault project URL must be read before extension installation",
  );
  assert.ok(
    position("select decrypted_secret into v_secret_key") < extensionInstall,
    "Vault key must be read before extension installation",
  );
});

test("scheduler verifies both worker queue RPC signatures before installing pg_net", () => {
  const queueGuard = position("to_regprocedure('public.proofport_claim_paystack_webhook_events(text,integer,integer,boolean)')");
  const extensionInstall = position("create extension if not exists pg_net with schema extensions");

  assert.ok(queueGuard < extensionInstall);
  assert.match(schedulerSql, /to_regprocedure\('public\.proofport_claim_notification_email_deliveries\(integer,integer\)'\)/);
});

test("scheduler checks pg_net availability and extensions schema before installing it", () => {
  const availabilityCheck = position("pg_available_extensions where name='pg_net'");
  const schemaCheck = position("to_regnamespace('extensions') is null");
  const extensionInstall = position("create extension if not exists pg_net with schema extensions");

  assert.ok(availabilityCheck < extensionInstall);
  assert.ok(schemaCheck < extensionInstall);
});

test("scheduler only replaces its own worker jobs and preserves the expiry worker", () => {
  const loopStart = position("for v_job in");
  const loopEnd = position("end loop;");
  const unscheduleBlock = schedulerSql.slice(loopStart, loopEnd);

  assert.match(unscheduleBlock, /proofport-paystack-webhook-recovery/);
  assert.match(unscheduleBlock, /proofport-email-notification-delivery/);
  assert.doesNotMatch(unscheduleBlock, /proofport-expiry-notification-worker/);
  assert.match(schedulerSql, /'proofport-expiry-notification-worker'/);
});

test("scheduler uses bounded batches and the intended worker cadences", () => {
  assert.match(schedulerSql, /'proofport-paystack-webhook-recovery',\s+'\* \* \* \* \*'/);
  assert.match(schedulerSql, /'proofport-email-notification-delivery',\s+'\*\/5 \* \* \* \*'/);
  assert.equal((schedulerSql.match(/'limit':25/g) || []).length, 0);
  assert.equal((schedulerSql.match(/\\"limit\\":25/g) || []).length, 0);
  assert.equal((schedulerSql.match(/'\{\\"limit\\":25\}'::jsonb/g) || []).length, 0);
  assert.equal((schedulerSql.match(/limit/g) || []).length, 2);
  assert.match(schedulerSql, /body := '\{"limit":25\}'::jsonb/);
});
