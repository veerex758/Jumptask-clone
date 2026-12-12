import test from 'node:test';
import assert from 'node:assert/strict';
import { buildRenewalCalendar, buildRenewalTasks, renewalTasksToCsv } from '../src/renewals.js';

const DOCS = [
  { id: 'a', name: 'Tax clearance', category: 'Tax', issuer: 'FIRS', expiryDate: '2026-12-11' },
  { id: 'b', name: 'CAC certificate', category: 'Registration', expiryDate: '2026-12-25' },
  { id: 'c', name: 'Insurance', category: 'Compliance', expiryDate: '2027-03-11' },
  { id: 'd', name: 'No expiry', expiryDate: '' },
  { id: 'e', name: 'Invalid date', expiryDate: '2027-02-30' },
];

test('renewal calendar groups only valid expiries in the requested month', () => {
  const calendar = buildRenewalCalendar(DOCS, 2026, 11);
  assert.equal(calendar.daysInMonth, 31);
  assert.equal(calendar.firstWeekday, 2);
  assert.deepEqual(calendar.events.map((event) => event.id), ['a', 'b']);
  assert.equal(calendar.eventsByDate['2026-12-25'][0].name, 'CAC certificate');
});

test('renewal tasks include overdue and upcoming documents through the horizon', () => {
  const tasks = buildRenewalTasks(DOCS, '2026-12-11', 90);
  assert.deepEqual(tasks.map((task) => task.id), ['a', 'b', 'c']);
  assert.equal(tasks[0].status, 'Due today');
  assert.equal(tasks[1].status, 'Due soon');
  assert.equal(tasks[2].status, 'Upcoming');
  assert.equal(tasks[2].daysUntil, 90);
});

test('renewal task list keeps all overdue items and excludes unknown or invalid dates', () => {
  const tasks = buildRenewalTasks([
    { id: 'old', name: 'Expired TCC', expiryDate: '2026-10-01' },
    { id: 'unknown', expiryDate: '' },
    { id: 'invalid', expiryDate: '2026-02-30' },
  ], '2026-12-11', 30);
  assert.equal(tasks.length, 1);
  assert.equal(tasks[0].status, 'Overdue');
  assert.equal(tasks[0].daysUntil, -71);
});

test('CSV export escapes quotes and includes a UTF-8 BOM and headers', () => {
  const csv = renewalTasksToCsv([{ name: 'Tax "Clearance"', category: 'Tax', issuer: 'FIRS', expiryDate: '2026-12-25', daysUntil: 14, status: 'Due soon', action: 'Start renewal now' }]);
  assert.ok(csv.startsWith('\uFEFF"Document","Category"'));
  assert.match(csv, /"Tax ""Clearance"""/);
  assert.match(csv, /"Due soon"/);
});

test('renewal CSV neutralises spreadsheet formulas without stringifying numeric day counts', () => {
  const csv = renewalTasksToCsv([
    { name: '=HYPERLINK("https://bad.example")', category: '  +SUM(1,2)', issuer: '-1+cmd', expiryDate: '2026-12-25', daysUntil: -71, status: '@SUM(1,2)', action: 'Review renewal' },
  ]);
  assert.ok(csv.includes("\"'=HYPERLINK"));
  assert.ok(csv.includes("\"'  +SUM(1,2)\""));
  assert.ok(csv.includes("\"'-1+cmd\""));
  assert.ok(csv.includes("\"'@SUM(1,2)\""));
  assert.ok(csv.includes("\"-71\""));
});
