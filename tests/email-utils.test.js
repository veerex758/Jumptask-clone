import test from "node:test";
import assert from "node:assert/strict";
import { isValidEmailAddress, sanitizeEmailSubject } from "../src/email-utils.js";

test("email validation accepts normal addresses and trims surrounding whitespace", () => {
  assert.equal(isValidEmailAddress("owner@example.com"), true);
  assert.equal(isValidEmailAddress("  finance.team@example.ng  "), true);
});

test("email validation rejects missing or malformed addresses", () => {
  for (const value of ["", "not-an-email", "owner@", "@example.com", "owner@example", "owner@@example.com", "owner name@example.com", "owner\n@example.com"]) {
    assert.equal(isValidEmailAddress(value), false, "Expected " + JSON.stringify(value) + " to be rejected");
  }
});

test("email validation rejects addresses longer than the email limit", () => {
  assert.equal(isValidEmailAddress("a".repeat(245) + "@example.com"), false);
});

test("email subjects remove line breaks and tabs before reaching the provider", () => {
  assert.equal(
    sanitizeEmailSubject("Quarterly update\r\nBcc: attacker@example.com\t"),
    "Quarterly update Bcc: attacker@example.com"
  );
});

test("email subjects use a fallback and are length-limited", () => {
  assert.equal(sanitizeEmailSubject(" \r\n\t "), "Workspace update");
  assert.equal(sanitizeEmailSubject("x".repeat(200)).length, 160);
});
