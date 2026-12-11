import test from 'node:test';
import assert from 'node:assert/strict';
import {
  buildAssistantResponse,
  calculateReadiness,
  checklistCoverage,
  getExpiryInfo,
  getStoragePath,
  isAcceptedDocument,
  suggestDocumentMatches,
} from '../src/domain.js';

const WORKSPACE = '0f2f2c64-5f30-4c96-8bca-6b54b2f0f887';
const TODAY = '2026-12-11';

test('expiry status distinguishes current, expiring, expired and unknown dates', () => {
  assert.deepEqual(getExpiryInfo({ expiryDate: '2027-01-20' }, TODAY), { key: 'current', label: 'Current' });
  assert.deepEqual(getExpiryInfo({ expiryDate: '2026-12-25' }, TODAY), { key: 'warn', label: 'Expires in 14 days' });
  assert.deepEqual(getExpiryInfo({ expiryDate: TODAY }, TODAY), { key: 'warn', label: 'Expires today' });
  assert.deepEqual(getExpiryInfo({ expiryDate: '2026-12-10' }, TODAY), { key: 'expired', label: 'Expired 1 day ago' });
  assert.equal(getExpiryInfo({}, TODAY).key, 'unknown');
  assert.equal(getExpiryInfo({ expiryDate: '2026-02-30' }, TODAY).key, 'unknown');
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

test('readiness score rewards a complete profile, core evidence and current dates', () => {
  const profile = { name: 'Northstar Ltd', registrationRef: 'RC123', offering: 'Civil works', sector: 'Construction', country: 'Nigeria' };
  const documents = [
    { id: 'a', name: 'CAC certificate', category: 'Business registration', expiryDate: '2027-12-01' },
    { id: 'b', name: 'Tax clearance', category: 'Tax documentation', expiryDate: '2027-05-01' },
    { id: 'c', name: 'Bank reference', category: 'Bank reference / capability', expiryDate: '2027-08-01' },
    { id: 'd', name: 'Completion certificate', category: 'Past project evidence', expiryDate: '2027-08-01' },
    { id: 'e', name: 'HSE permit', category: 'Insurance / HSE', expiryDate: '2027-08-01' },
  ];
  const result = calculateReadiness(profile, documents, [], TODAY);
  assert.equal(result.score, 100);
  assert.equal(result.band, 'Strong foundation');
  assert.deepEqual(result.missingEvidence, []);
  const weaker = calculateReadiness({ name: 'Northstar Ltd' }, [{ id: 'a', name: 'Expired CAC', category: 'Business registration', expiryDate: '2026-10-01' }], [], TODAY);
  assert.ok(weaker.score < result.score);
  assert.ok(weaker.expired.length === 1);
});

test('buyer checklist readiness distinguishes linked evidence from a human-reviewed match', () => {
  const docs = [{ id: 'd1', name: 'CAC Certificate', category: 'Business registration', expiryDate: '2027-01-20' }];
  const checklist = { buyer: 'Buyer A', opportunity: 'Supplier onboarding', requirements: [{ id: 'r1', label: 'CAC registration', documentId: 'd1' }, { id: 'r2', label: 'Valid tax clearance', documentId: null }] };
  const result = calculateReadiness({ name: 'A', registrationRef: 'RC', offering: 'Goods', sector: 'Trade', country: 'Nigeria' }, docs, [checklist], TODAY);
  assert.equal(result.checklistGaps.length, 2);
  assert.equal(result.checklistGaps[0].status, 'Needs manual review');
  assert.equal(result.checklistGaps[1].status, 'Missing');
  assert.equal(result.checklistScore, 3);
});

test('only mandatory requirements affect opportunity readiness scoring', () => {
  const docs = [{ id: 'd1', name: 'CAC Certificate', category: 'Business registration', expiryDate: '2027-01-20' }];
  const checklist = { buyer: 'Buyer A', opportunity: 'Supplier onboarding', requirements: [
    { id: 'r1', label: 'CAC registration', documentId: 'd1', isMandatory: true, manualOverrideStatus: 'Matched', manualOverrideReason: 'Checked against buyer clause 4.' },
    { id: 'r2', label: 'Optional brochure', documentId: null, isMandatory: false },
  ] };
  const result = calculateReadiness({}, docs, [checklist], TODAY);
  assert.equal(result.checklistScore, 15);
  assert.equal(result.checklistGaps.length, 0);
  assert.equal(result.optionalChecklistGaps.length, 1);
  assert.equal(result.mandatoryChecklistCount, 1);
  assert.equal(result.optionalChecklistCount, 1);
});

test('expiring soon manual review receives partial credit but remains an outstanding gap', () => {
  const checklist = { buyer: 'Buyer A', opportunity: 'Renewal', requirements: [
    { id: 'r1', label: 'Tax clearance', documentId: 'd1', isMandatory: true, manualOverrideStatus: 'Expiring soon', manualOverrideReason: 'Buyer accepts until closing date.' },
  ] };
  const docs = [{ id: 'd1', name: 'Tax clearance', category: 'Tax documentation', expiryDate: '2026-12-25' }];
  const result = calculateReadiness({}, docs, [checklist], TODAY);
  assert.equal(result.checklistScore, 11);
  assert.equal(result.checklistGaps[0].status, 'Expiring soon');
});

test('unreviewed optional evidence remains an optional gap without reducing readiness', () => {
  const checklist = { buyer: 'Buyer A', opportunity: 'Renewal', requirements: [
    { id: 'r1', label: 'Mandatory tax clearance', documentId: null, isMandatory: true },
    { id: 'r2', label: 'Optional brochure', documentId: null, isMandatory: false },
  ] };
  const result = calculateReadiness({}, [], [checklist], TODAY);
  assert.equal(result.checklistScore, 0);
  assert.equal(result.checklistGaps.length, 1);
  assert.equal(result.optionalChecklistGaps.length, 1);
});

test('requirement matching ranks same-category documents above unrelated files', () => {
  const docs = [
    { id: 'tax', name: 'FIRS Tax Clearance Certificate', category: 'Tax documentation', expiryDate: '2027-02-01' },
    { id: 'old-tax', name: 'Expired tax clearance certificate', category: 'Tax documentation', expiryDate: '2026-12-01' },
    { id: 'bank', name: 'Bank reference letter', category: 'Bank reference / capability', expiryDate: '2027-02-01' },
  ];
  const matches = suggestDocumentMatches('Current tax clearance certificate / TIN evidence', docs, TODAY);
  assert.equal(matches[0].document.id, 'tax');
  assert.ok(matches[0].score > matches[1].score);
  assert.equal(matches.some((match) => match.document.id === 'old-tax'), false);
});

test('assistant guidance stays grounded in known expired documents and warns about verification', () => {
  const answer = buildAssistantResponse('Which documents should I renew?', {}, [
    { id: 'x', name: 'Expired tax clearance', category: 'Tax documentation', expiryDate: '2026-12-01' },
  ], [], TODAY);
  assert.match(answer, /Expired tax clearance/);
  assert.match(answer, /does not authenticate files/i);
});

test('readiness exposes configured checklist completion separately from eligibility scoring', () => {
  const checklist = {
    buyer: 'Buyer B',
    opportunity: '2027 prequalification',
    completionRules: { minimumCompletionPercent: 75, includeOptionalRequirements: true, allowExpiringSoon: true },
    requirements: [
      { id: 'r1', label: 'Registration', isMandatory: true, manualOverrideStatus: 'Matched' },
      { id: 'r2', label: 'Tax clearance', isMandatory: true, manualOverrideStatus: 'Expiring soon' },
      { id: 'r3', label: 'Optional profile', isMandatory: false, manualOverrideStatus: 'Missing' },
    ],
  };
  const result = calculateReadiness({}, [], [checklist], TODAY);
  assert.deepEqual(result.checklistCompletions[0], {
    buyer: 'Buyer B',
    opportunity: '2027 prequalification',
    totalRequirements: 3,
    completedRequirements: 2,
    remainingRequirements: 1,
    percentage: 67,
    minimumCompletionPercent: 75,
    thresholdMet: false,
    includedOptionalRequirements: true,
    allowExpiringSoon: true,
    excludedOptionalRequirements: 0,
    mandatoryRequirements: 2,
    optionalRequirements: 1,
  });
  assert.equal(result.checklistGaps.length, 1);
  assert.equal(result.checklistGaps[0].status, 'Expiring soon');
});

test('readiness applies strict checklist progress defaults to older saved checklists', () => {
  const checklist = {
    buyer: 'Buyer C',
    opportunity: 'Existing checklist',
    requirements: [
      { id: 'r1', label: 'Registration', isMandatory: true, manualOverrideStatus: 'Matched' },
      { id: 'r2', label: 'Optional brochure', isMandatory: false, manualOverrideStatus: 'Missing' },
    ],
  };
  const result = calculateReadiness({}, [], [checklist], TODAY);
  assert.equal(result.checklistCompletions[0].totalRequirements, 1);
  assert.equal(result.checklistCompletions[0].percentage, 100);
  assert.equal(result.checklistCompletions[0].thresholdMet, true);
  assert.equal(result.checklistCompletions[0].excludedOptionalRequirements, 1);
});
