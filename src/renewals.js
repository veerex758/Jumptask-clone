const DAY_MS = 86400000;

function parseDate(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const date = new Date(value + 'T00:00:00.000Z');
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value ? date : null;
}

function daysBetween(date, today) {
  return Math.round((date.getTime() - today.getTime()) / DAY_MS);
}

export function buildRenewalCalendar(documents = [], year, month) {
  if (!Number.isInteger(year) || year < 1970 || year > 9999 || !Number.isInteger(month) || month < 0 || month > 11) {
    throw new TypeError('A valid calendar year and month are required.');
  }
  const firstDay = new Date(Date.UTC(year, month, 1));
  const daysInMonth = new Date(Date.UTC(year, month + 1, 0)).getUTCDate();
  const events = (Array.isArray(documents) ? documents : [])
    .filter((document) => parseDate(document?.expiryDate)?.getUTCFullYear() === year
      && parseDate(document?.expiryDate)?.getUTCMonth() === month)
    .map((document) => ({
      id: String(document.id || ''),
      name: String(document.name || 'Untitled document'),
      category: String(document.category || 'Other evidence'),
      expiryDate: document.expiryDate,
    }))
    .sort((a, b) => a.expiryDate.localeCompare(b.expiryDate) || a.name.localeCompare(b.name));
  const eventsByDate = events.reduce((groups, event) => {
    (groups[event.expiryDate] ||= []).push(event);
    return groups;
  }, {});
  return {
    year,
    month,
    firstWeekday: firstDay.getUTCDay(),
    daysInMonth,
    events,
    eventsByDate,
  };
}

export function buildRenewalTasks(documents = [], todayISO, horizonDays = 90) {
  const today = parseDate(todayISO);
  if (!today) throw new TypeError('A valid current date is required.');
  if (!Number.isInteger(horizonDays) || horizonDays < 0 || horizonDays > 366) {
    throw new RangeError('Renewal horizon must be between 0 and 366 days.');
  }
  return (Array.isArray(documents) ? documents : [])
    .map((document) => {
      const expiry = parseDate(document?.expiryDate);
      if (!expiry) return null;
      const daysUntil = daysBetween(expiry, today);
      if (daysUntil > horizonDays) return null;
      const status = daysUntil < 0 ? 'Overdue' : daysUntil === 0 ? 'Due today' : daysUntil <= 30 ? 'Due soon' : 'Upcoming';
      const action = daysUntil < 0 ? 'Renew or replace this expired document'
        : daysUntil === 0 ? 'Renew this document today'
          : daysUntil <= 30 ? 'Start renewal now'
            : 'Plan renewal before the due date';
      return {
        id: String(document.id || ''),
        name: String(document.name || 'Untitled document'),
        category: String(document.category || 'Other evidence'),
        issuer: String(document.issuer || ''),
        expiryDate: document.expiryDate,
        daysUntil,
        status,
        action,
      };
    })
    .filter(Boolean)
    .sort((a, b) => a.daysUntil - b.daysUntil || a.name.localeCompare(b.name));
}

function csvCell(value) {
  const isFiniteNumber = typeof value === 'number' && Number.isFinite(value);
  let text = String(value ?? '');
  // Quoting alone does not prevent spreadsheet applications from evaluating formulas.
  // Keep numeric values (including negative day counts) numeric, but prefix untrusted text.
  if (!isFiniteNumber && /^[\\u0000-\\u0020\\uFEFF]*[=+\\-@]/.test(text)) text = "'" + text;
  return '"' + text.replaceAll('"', '""') + '"';
}

export function renewalTasksToCsv(tasks = []) {
  const rows = [
    ['Document', 'Category', 'Issuer', 'Expiry date', 'Days until expiry', 'Status', 'Suggested action'],
    ...(Array.isArray(tasks) ? tasks : []).map((task) => [
      task.name, task.category, task.issuer, task.expiryDate, task.daysUntil, task.status, task.action,
    ]),
  ];
  return '\uFEFF' + rows.map((row) => row.map(csvCell).join(',')).join('\r\n') + '\r\n';
}
