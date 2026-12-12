import test from 'node:test';
import assert from 'node:assert/strict';
import { createZipStore, crc32, readZipStore } from '../src/zip-store.js';

test('CRC-32 matches the standard check value', () => {
  assert.equal(crc32('123456789'), 0xcbf43926);
});

test('ZIP store archive writes local headers, UTF-8 names and central directory', async () => {
  const archive = createZipStore([
    { name: 'INDEX.txt', data: 'ProofPort pack' },
    { name: 'documents/01_cac.pdf', data: new Uint8Array([0, 1, 2, 255]) },
    { name: 'documents/02_licence-é.pdf', data: new Uint8Array([9, 8, 7]) },
  ], { date: new Date('2026-12-11T12:00:00.000Z') });

  assert.equal(archive.type, 'application/zip');
  const bytes = new Uint8Array(await archive.arrayBuffer());
  const view = new DataView(bytes.buffer);
  assert.equal(view.getUint32(0, true), 0x04034b50);
  const eocdOffset = bytes.length - 22;
  assert.equal(view.getUint32(eocdOffset, true), 0x06054b50);
  assert.equal(view.getUint16(eocdOffset + 10, true), 3);
  const centralOffset = view.getUint32(eocdOffset + 16, true);
  assert.equal(view.getUint32(centralOffset, true), 0x02014b50);

  const names = [];
  let cursor = centralOffset;
  for (let i = 0; i < 3; i += 1) {
    assert.equal(view.getUint32(cursor, true), 0x02014b50);
    const nameLength = view.getUint16(cursor + 28, true);
    const extraLength = view.getUint16(cursor + 30, true);
    const commentLength = view.getUint16(cursor + 32, true);
    names.push(new TextDecoder().decode(bytes.slice(cursor + 46, cursor + 46 + nameLength)));
    cursor += 46 + nameLength + extraLength + commentLength;
  }
  assert.deepEqual(names, ['INDEX.txt', 'documents/01_cac.pdf', 'documents/02_licence-é.pdf']);
  assert.equal(cursor, eocdOffset);
});

test('ZIP builder rejects traversal, duplicate names and oversized packs', () => {
  assert.throws(() => createZipStore([{ name: '../escape.txt', data: 'x' }]), /parent-directory/);
  assert.throws(() => createZipStore([{ name: 'a.txt', data: 'x' }, { name: 'a.txt', data: 'y' }]), /Duplicate/);
  assert.throws(() => createZipStore([{ name: 'a.txt', data: new Uint8Array(50 * 1024 * 1024 + 1) }]), /50 MB/);
});


test('ZIP reader round-trips entries and verifies their CRC checksums', async () => {
  const original = [
    { name: 'backup.json', data: JSON.stringify({ format: 'proofport-full-backup-v1' }) },
    { name: 'documents/doc-1/current.pdf', data: new Uint8Array([37, 80, 68, 70, 0, 1, 2, 255]) },
  ];
  const archive = createZipStore(original, { date: new Date('2026-12-11T12:00:00.000Z') });
  const entries = await readZipStore(archive);
  assert.deepEqual(entries.map((entry) => entry.name), original.map((entry) => entry.name));
  assert.equal(new TextDecoder().decode(entries[0].data), original[0].data);
  assert.deepEqual([...entries[1].data], [...original[1].data]);
});

test('ZIP reader rejects corrupt, unsafe and unsupported archives', async () => {
  const archive = createZipStore([{ name: 'backup.json', data: 'safe' }]);
  const corrupt = new Uint8Array(await archive.arrayBuffer());
  const view = new DataView(corrupt.buffer);
  const dataOffset = 30 + view.getUint16(26, true) + view.getUint16(28, true);
  corrupt[dataOffset] ^= 0xff;
  await assert.rejects(() => readZipStore(corrupt), /checksum/i);

  await assert.rejects(() => readZipStore(new Uint8Array([1, 2, 3])), /ZIP/i);
  await assert.rejects(() => readZipStore(archive, { maxBytes: 2 }), /size|limit/i);
});

test('ZIP store supports 1,000 documents plus the backup manifest', async () => {
  const files = Array.from({ length: 1001 }, (_, index) => ({ name: index === 0 ? 'backup.json' : `documents/${index}/file.pdf`, data: new Uint8Array([index % 256]) }));
  const archive = createZipStore(files);
  const entries = await readZipStore(archive, { maxEntries: 1001 });
  assert.equal(entries.length, 1001);
  assert.equal(entries[0].name, 'backup.json');
  assert.throws(() => createZipStore([...files, { name: 'too-many.txt', data: 'x' }]), /1001 files/);
});
