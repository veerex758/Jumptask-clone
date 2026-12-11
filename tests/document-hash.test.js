import test from 'node:test';
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { hashDocumentBlob } from '../src/document-hash.js';

test('SHA-256 hash is stable for identical document bytes', async () => {
  const first = new Blob(['ProofPort evidence file']);
  const second = new Blob(['ProofPort evidence file']);
  assert.equal(await hashDocumentBlob(first, webcrypto), await hashDocumentBlob(second, webcrypto));
});

test('SHA-256 hash changes when document bytes change', async () => {
  const first = new Blob(['document A']);
  const second = new Blob(['document B']);
  assert.notEqual(await hashDocumentBlob(first, webcrypto), await hashDocumentBlob(second, webcrypto));
});

test('hash is independent of filename and MIME metadata', async () => {
  const bytes = new TextEncoder().encode('same bytes');
  const pdf = new File([bytes], 'first.pdf', { type: 'application/pdf' });
  const renamed = new File([bytes], 'renamed.csv', { type: 'text/csv' });
  assert.equal(await hashDocumentBlob(pdf, webcrypto), await hashDocumentBlob(renamed, webcrypto));
});

test('hashing rejects unsupported values and unavailable WebCrypto', async () => {
  await assert.rejects(() => hashDocumentBlob('not a file', webcrypto), /Blob or File/);
  await assert.rejects(() => hashDocumentBlob(new Blob(['x']), {}), /unavailable/);
});
