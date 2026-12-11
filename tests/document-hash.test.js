import test from 'node:test';
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { findDuplicateDocument, hashDocumentBlob } from '../src/document-hash.js';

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

test('duplicate matching finds identical bytes despite a different filename', async () => {
  const original = new Blob(['identical evidence']);
  const incoming = new File(['identical evidence'], 'renamed.pdf', { type: 'application/pdf' });
  const documents = [{ id: 'doc-1', name: 'old-name.pdf', size: original.size }];
  const result = await findDuplicateDocument(incoming, documents, async () => original, new Map(), webcrypto);
  assert.equal(result.duplicate, documents[0]);
  assert.match(result.hash, /^[a-f0-9]{64}$/);
});

test('duplicate matching ignores different-size documents without downloading them', async () => {
  const documents = [{ id: 'doc-1', name: 'larger.pdf', size: 100 }];
  let loads = 0;
  const result = await findDuplicateDocument(new Blob(['small']), documents, async () => { loads += 1; }, new Map(), webcrypto);
  assert.equal(result.duplicate, null);
  assert.equal(loads, 0);
});

test('duplicate matching does not match different bytes of equal size', async () => {
  const original = new Blob(['file A']);
  const incoming = new Blob(['file B']);
  const documents = [{ id: 'doc-1', name: 'file-a.pdf', size: original.size }];
  const result = await findDuplicateDocument(incoming, documents, async () => original, new Map(), webcrypto);
  assert.equal(result.duplicate, null);
});

test('duplicate matching caches existing hashes between checks', async () => {
  const original = new Blob(['cached evidence']);
  const documents = [{ id: 'doc-1', name: 'cached.pdf', size: original.size }];
  const cache = new Map();
  let loads = 0;
  const load = async () => { loads += 1; return original; };
  await findDuplicateDocument(new Blob(['different']), documents, load, cache, webcrypto);
  await findDuplicateDocument(new Blob(['other doc bytes']), documents, load, cache, webcrypto);
  assert.equal(loads, 1);
});

test('duplicate matching can exclude the document being versioned', async () => {
  const original = new Blob(['same bytes']);
  const documents = [{ id: 'doc-1', name: 'current.pdf', size: original.size }];
  const result = await findDuplicateDocument(original, documents, async () => original, new Map(), webcrypto, 'doc-1');
  assert.equal(result.duplicate, null);
});

test('hashing rejects unsupported values, unavailable WebCrypto, and unreadable candidates', async () => {
  await assert.rejects(() => hashDocumentBlob('not a file', webcrypto), /Blob or File/);
  await assert.rejects(() => hashDocumentBlob(new Blob(['x']), {}), /unavailable/);
  const doc = { id: 'doc-1', name: 'unreadable.pdf', size: 1 };
  await assert.rejects(() => findDuplicateDocument(new Blob(['x']), [doc], async () => null, new Map(), webcrypto), /Could not inspect/);
});

test('existing document hashes are passed to persistence callback exactly once', async () => {
  const original = new Blob(['stored evidence']);
  const document = { id: 'doc-hash-persist', name: 'stored.pdf', size: original.size };
  const persisted = [];
  const result = await findDuplicateDocument(
    new Blob(['new and different evidence']),
    [document],
    async () => original,
    new Map(),
    webcrypto,
    null,
    async (item, hash) => persisted.push({ id: item.id, hash }),
  );
  assert.equal(result.duplicate, null);
  assert.equal(persisted.length, 1);
  assert.equal(persisted[0].id, document.id);
  assert.match(persisted[0].hash, /^[a-f0-9]{64}$/);
});

test('persisted fingerprints are exposed to the callback even when cached', async () => {
  const original = new Blob(['cached fingerprint']);
  const document = { id: 'doc-hash-cached', name: 'cached.pdf', size: original.size };
  const hash = await hashDocumentBlob(original, webcrypto);
  const cache = new Map([[document.id, hash]]);
  let callbacks = 0;
  await findDuplicateDocument(new Blob(['different length']), [document], async () => original, cache, webcrypto, null, async () => { callbacks += 1; });
  assert.equal(callbacks, 1);
});
