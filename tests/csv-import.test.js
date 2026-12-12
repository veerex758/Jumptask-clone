import test from "node:test";
import assert from "node:assert/strict";
import { csvCell, importFingerprint, normaliseImportDate, parseCSV } from "../src/csv-import.js";

test("parses headers, commas, doubled quotes and multiline fields", () => {
  assert.deepEqual(parseCSV(
    'date,amount,description,counterparty\r\n' +
    '2026-11-01,1250,"Office supplies, stationery","Buyer ""North""\nLtd"\r\n'
  ), [
    ["date", "amount", "description", "counterparty"],
    ["2026-11-01", "1250", "Office supplies, stationery", 'Buyer "North"\nLtd'],
  ]);
});

test("ignores blank rows and keeps whitespace-only rows out of the parsed result", () => {
  assert.deepEqual(parseCSV('date,amount\n\n2026-11-01,100\r\n   , \r\n'), [
    ["date", "amount"],
    ["2026-11-01", "100"],
  ]);
});

test("rejects unmatched quoted fields and non-text input", () => {
  assert.throws(() => parseCSV('date,description\n2026-11-01,"unfinished'), /unmatched quotation mark/);
  assert.throws(() => parseCSV(null), /must be text/);
});

test("enforces the 20,000 data-row limit", () => {
  const rows = ["date,amount", ...Array.from({ length: 20001 }, (_, index) => `2026-01-01,${index + 1}`)];
  assert.throws(() => parseCSV(rows.join("\n")), /20,000 CSV data rows/);
});

test("normalises ISO and DD/MM/YYYY dates and rejects impossible dates", () => {
  assert.equal(normaliseImportDate("2024-02-29"), "2024-02-29");
  assert.equal(normaliseImportDate("29/02/2024"), "2024-02-29");
  assert.equal(normaliseImportDate("1-12-2026"), "2026-12-01");
  assert.equal(normaliseImportDate("29/02/2025"), null);
  assert.equal(normaliseImportDate("2026-13-01"), null);
  assert.equal(normaliseImportDate("tomorrow"), null);
});

test("fingerprints use the reference when available and normalise case/whitespace", () => {
  const one = {
    date: "2026-11-01", type: "income", amount: 100.5,
    reference: " INV-001 ", party: "Buyer A", description: "First sale", category: "Sales",
  };
  const two = {
    date: "2026-11-01", type: "income", amount: "100.50",
    reference: "inv-001", party: "Different buyer", description: "Different text", category: "Other",
  };
  assert.equal(importFingerprint(one), importFingerprint(two));
});

test("fingerprints distinguish records without references by party, description and category", () => {
  const base = { date: "2026-11-01", type: "expense", amount: 20, party: "Office Depot", description: "Paper", category: "Office" };
  assert.equal(importFingerprint(base), importFingerprint({ ...base, party: " office   depot ", description: " PAPER " }));
  assert.notEqual(importFingerprint(base), importFingerprint({ ...base, description: "Ink" }));
});

test("CSV export quotes cells and neutralises spreadsheet formula prefixes", () => {
  assert.equal(csvCell('Buyer "North"'), '"Buyer ""North"""');
  assert.equal(csvCell('=HYPERLINK("https://bad.example")'), '"' + "'=HYPERLINK(" + '""https://bad.example"")' + '"' );
  assert.equal(csvCell("   +SUM(1,2)"), '"' + "'   +SUM(1,2)" + '"' );
  assert.equal(csvCell(null), '""');
});

test("parses UTF-8 BOM-prefixed CSV headers from spreadsheet exports", () => {
  const input = String.fromCharCode(0xFEFF) + 'date,amount,description\r\n2026-12-01,250,"Office supplies"';
  assert.deepEqual(parseCSV(input), [
    ["date", "amount", "description"],
    ["2026-12-01", "250", "Office supplies"],
  ]);
});
