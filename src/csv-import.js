function isValidDateISO(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(value + "T00:00:00Z");
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
}

export function parseCSV(text) {
  if (typeof text !== "string") throw new TypeError("CSV input must be text");
  const rows = [];
  let row = [], value = "", quoted = false;

  for (let i = 0; i < text.length; i += 1) {
    const character = text[i], next = text[i + 1];
    if (character === '"' && quoted && next === '"') {
      value += '"';
      i += 1;
    } else if (character === '"') {
      quoted = !quoted;
    } else if (character === "," && !quoted) {
      row.push(value);
      value = "";
    } else if ((character === "\n" || character === "\r") && !quoted) {
      if (character === "\r" && next === "\n") i += 1;
      row.push(value);
      if (row.some(cell => cell.trim())) rows.push(row);
      row = [];
      value = "";
      if (rows.length > 20001) {
        throw new Error("This prototype supports up to 20,000 CSV data rows per import");
      }
    } else {
      value += character;
    }
  }

  if (quoted) throw new Error("CSV has an unmatched quotation mark");
  row.push(value);
  if (row.some(cell => cell.trim())) rows.push(row);
  if (rows.length > 20001) {
    throw new Error("This prototype supports up to 20,000 CSV data rows per import");
  }
  return rows;
}

export function normaliseImportDate(raw) {
  const value = String(raw || "").trim();
  if (isValidDateISO(value)) return value;
  const match = value.match(/^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{4})$/);
  if (!match) return null;

  const day = Number(match[1]), month = Number(match[2]), year = Number(match[3]);
  const iso = `${year}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
  return isValidDateISO(iso) ? iso : null;
}

export function importFingerprint(record) {
  if (!record || typeof record !== "object") throw new TypeError("A transaction record is required");
  const normal = value => String(value || "").trim().toLowerCase().replace(/\s+/g, " ");
  const base = [record.date, record.type, Number(record.amount).toFixed(2)];
  return record.reference
    ? base.concat(normal(record.reference)).join("|")
    : base.concat(normal(record.party), normal(record.description), normal(record.category)).join("|");
}

export function csvCell(value) {
  let text = String(value ?? "");
  if (/^[\s]*[=+@-]/.test(text)) text = "'" + text;
  return '"' + text.replace(/"/g, '""') + '"';
}
