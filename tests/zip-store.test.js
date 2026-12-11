import test from 'node:test';
import assert from 'node:assert/strict';
import { createZipStore, crc32 } from '../src/zip-store.js';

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
