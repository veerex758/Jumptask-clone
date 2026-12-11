const ACCEPTED_MIME_TYPES = new Set([
  'application/pdf',
  'image/jpeg',
  'image/png',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'text/csv',
]);

export function isAcceptedDocument(file) {
  return Boolean(file && ACCEPTED_MIME_TYPES.has(file.type) && file.size <= 10 * 1024 * 1024);
}

export function getStoragePath(workspaceId, documentId, filename) {
  if (!/^[0-9a-f-]{36}$/i.test(String(workspaceId))) {
    throw new TypeError('Invalid workspace identifier');
  }
  if (!/^[a-z0-9_-]{4,64}$/i.test(String(documentId))) {
    throw new TypeError('Invalid document identifier');
  }
  const safeName = String(filename || 'document')
    .normalize('NFKD')
    .replace(/[^a-zA-Z0-9._-]+/g, '-')
    .replace(/^[.-]+|[.-]+$/g, '')
    .slice(0, 100) || 'document';
  return `${workspaceId}/${documentId}/${safeName}`;
}

export function getExpiryInfo(document, todayISO) {
  const value = document?.expiryDate;
  if (!value) return { key: 'unknown', label: 'No expiry date' };
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return { key: 'unknown', label: 'Expiry date not checked' };
  const expiry = new Date(`${value}T00:00:00Z`);
  if (!Number.isFinite(expiry.getTime()) || expiry.toISOString().slice(0, 10) !== value) {
    return { key: 'unknown', label: 'Expiry date not checked' };
  }
  const today = new Date(`${todayISO}T00:00:00Z`);
  if (!Number.isFinite(today.getTime())) return { key: 'unknown', label: 'Expiry date not checked' };
  const days = Math.ceil((expiry.getTime() - today.getTime()) / 86400000);
  if (days < 0) return { key: 'expired', label: `Expired ${Math.abs(days)} day${Math.abs(days) === 1 ? '' : 's'} ago` };
  if (days <= 30) return { key: 'warn', label: days === 0 ? 'Expires today' : `Expires in ${days} day${days === 1 ? '' : 's'}` };
  return { key: 'current', label: 'Current' };
}

export function checklistCoverage(checklist) {
  const requirements = Array.isArray(checklist?.requirements) ? checklist.requirements : [];
  const linked = requirements.filter((requirement) => Boolean(requirement.documentId)).length;
  return { total: requirements.length, linked, missing: requirements.length - linked };
}