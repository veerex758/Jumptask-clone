const EMAIL_ADDRESS_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function isValidEmailAddress(value) {
  const email = String(value ?? "").trim();
  return email.length <= 254 && EMAIL_ADDRESS_PATTERN.test(email);
}

export function sanitizeEmailSubject(value, fallback = "Workspace update") {
  const subject = String(value ?? "")
    .replace(/[\r\n\t]+/g, " ")
    .trim()
    .slice(0, 160);
  return subject || fallback;
}
