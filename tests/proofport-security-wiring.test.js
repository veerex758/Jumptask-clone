import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const read = async path => readFile(new URL('../' + path, import.meta.url), 'utf8');
const [app, scanner, deletion, retention, migration, schedule, html] = await Promise.all([
  read('app.js'),
  read('supabase/functions/proofport-scan-document/index.ts'),
  read('supabase/functions/proofport-delete-account/index.ts'),
  read('supabase/functions/proofport-retention-worker/index.ts'),
  read('supabase/migrations/20261218094846_proofport_security_and_privacy_controls.sql'),
  read('supabase/operations/schedule_proofport_retention_worker.sql'),
  read('index.html'),
]);

test('all browser file uploads go through the scan-before-publish helper', () => {
  const directUploads = app.match(/storage\.from\(BUCKET\)\.upload\(/g) || [];
  assert.equal(directUploads.length, 0, 'the app must not upload directly to the clean bucket');
  assert.match(app, /storage\.from\(QUARANTINE_BUCKET\)\.upload\(/);
  assert.match(app, /functions\.invoke\('proofport-scan-document'/);
  for (const marker of ['uploadScannedFile(file,path,mime', 'uploadScannedFile(file,path,file.type', 'uploadScannedFile(logoFile', 'uploadScannedFile(fileBlob,path,fileType']) {
    assert.ok(app.includes(marker), 'Missing scanned upload route: ' + marker);
  }
});

test('scanner checks authenticated workspace membership before reading quarantine objects', () => {
  const auth = scanner.indexOf('userClient.auth.getUser()');
  const membership = scanner.indexOf('admin.from("workspace_members")');
  const download = scanner.indexOf('.download(quarantinePath)');
  const remoteScan = scanner.indexOf('fetch(new URL("/scan"');
  const publish = scanner.indexOf('.upload(\n    destinationPath');
  assert.ok(auth >= 0 && membership > auth && download > membership && remoteScan > download && publish > remoteScan);
  assert.match(scanner, /scanResult\.status === "infected"/);
  assert.match(scanner, /scanResult\.status !== "clean"/);
});

test('account deletion requires recent authentication and preserves shared workspaces', () => {
  assert.match(deletion, /Date\.now\(\) \/ 1000 - authTime > 10 \* 60/);
  assert.match(deletion, /workspace owns a workspace with other members|workspace with other members/i);
  assert.match(deletion, /sharedMemberships\.length/);
  assert.match(deletion, /admin\.auth\.admin\.deleteUser\(actor\.id\)/);
  assert.match(deletion, /storage\.from\(bucket\)\.remove/);
});

test('retention UI degrades safely before its database migration is installed', () => {
  assert.match(app, /retentionSchemaReady=true/);
  assert.match(app, /checkedRetentionPolicy\(\)/);
  assert.match(app, /retentionSchemaReady=false/);
  assert.match(app, /Data retention controls are not installed in this environment yet/);
  assert.match(app, /deleteCard\.hidden=!retentionSchemaReady/);
  assert.match(html, /id="delete-account-card" hidden/);
});

test('retention is opt-in and has a bounded daily schedule', () => {
  assert.match(migration, /documents_after_days integer check \(documents_after_days is null or documents_after_days between 30 and 3650\)/);
  assert.match(migration, /documents_after_days integer[\s\S]*?activity_after_days integer[\s\S]*?checklists_after_days integer/);
  assert.match(retention, /Number\.isInteger\(policy\.documents_after_days\)/);
  assert.match(retention, /Number\.isInteger\(policy\.activity_after_days\)/);
  assert.match(retention, /Number\.isInteger\(policy\.checklists_after_days\)/);
  assert.match(schedule, /'40 2 \* \* \*'/);
  assert.match(schedule, /proofport-retention-worker/);
});

test('authenticated RPC wrappers are invokers and private helpers keep the definer boundary', () => {
  assert.match(migration, /create or replace function public\.proofport_create_workspace\(p_name text\)[\s\S]*?security invoker/i);
  assert.match(migration, /create or replace function public\.proofport_set_requirement_review\([\s\S]*?security invoker/i);
  assert.match(migration, /proofport_rpc\.proofport_create_workspace_impl[\s\S]*?security definer/i);
  assert.match(migration, /proofport_rpc\.proofport_set_requirement_review_impl[\s\S]*?security definer/i);
  assert.match(migration, /drop policy if exists proofport_documents_insert_editor on storage\.objects/i);
});
