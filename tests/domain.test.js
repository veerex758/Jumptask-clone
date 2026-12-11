import test from 'node:test';
import assert from 'node:assert/strict';
import { checklistCoverage, getExpiryInfo, getStoragePath, isAcceptedDocument } from '../src/domain.js';

const WORKSPACE = '0f2f2c64-5f30-4c96-8bca-6b54b2f0f887';

test('expiry status distinguishes current, expiring, expired and unknown dates', () => {
  assert.deepEqual(getExpiryInfo({ expiryDate: '2027-01-20' }, '2026-12-11'), { key: 'current', label: 'Current' });
  assert.deepEqual(getExpiryInfo({ expiryDate: '2026-12-25' }, '2026-12-11'), { key: 'warn', label: 'Expires in 14 days' });
  assert.deepEqual(getExpiryInfo({ expiryDate: '2026-12-11' }, '2026-12-11'), { key: 'warn', label: 'Expires today' });
  assert.deepEqual(getExpiryInfo({ expiryDate: '2026-12-10' }, '2026-12-11'), { key: 'expired', label: 'Expired 1 day ago' });
  assert.equal(getExpiryInfo({}, '2026-12-11').key, 'unknown');
  assert.equal(getExpiryInfo({ expiryDate: '2026-02-30' }, '2026-12-11').key, 'unknown');
});

test('storage keys are rooted in a validated tenant and sanitise user filenames', () => {
  assert.equal(getStoragePath(WORKSPACE, 'abc1234', '../../CAC certificate.pdf'), `${WORKSPACE}/abc1234/CAC-certificate.pdf`);
  assert.throws(() => getStoragePath('../other-workspace', 'abc1234', 'a.pdf'), /workspace identifier/);
  assert.throws(() => getStoragePath(WORKSPACE, '../../other', 'a.pdf'), /document identifier/);
});

test('document type and size rules match private bucket limits', () => {
  assert.equal(isAcceptedDocument({ type: 'application/pdf', size: 1024 }), true);
  assert.equal(isAcceptedDocument({ type: 'application/octet-stream', size: 1024 }), false);
  assert.equal(isAcceptedDocument({ type: 'application/pdf', size: 10 * 1024 * 1024 + 1 }), false);
});

test('checklist coverage counts mapped and missing requirements', () => {
  assert.deepEqual(checklistCoverage({ requirements: [{ documentId: 'doc-1' }, { documentId: null }, {}] }), { total: 3, linked: 1, missing: 2 });
  assert.deepEqual(checklistCoverage(null), { total: 0, linked: 0, missing: 0 });
});