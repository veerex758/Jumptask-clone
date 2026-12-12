import { evaluateChecklistCompletion, normalizeChecklistCompletionRules } from './checklist-rules.js';

const ACCEPTED_MIME_TYPES = new Set([
  'application/pdf',
  'image/jpeg',
  'image/png',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'text/csv',
]);

const CORE_DOCUMENT_GROUPS = [
  { key: 'registration', label: 'Business registration', pattern: /\b(cac|registration|incorporat|certificate of incorporation|business name)\b/i },
  { key: 'tax', label: 'Tax documentation', pattern: /\b(tax|tin|tax clearance|tcc|firs|revenue authority)\b/i },
  { key: 'bank', label: 'Bank reference / capability', pattern: /\b(bank|banker|reference letter|account confirmation|capability letter)\b/i },
  { key: 'projects', label: 'Past-project evidence', pattern: /\b(project|past work|similar work|completion certificate|contract award|purchase order|work experience)\b/i },
  { key: 'compliance', label: 'Sector / statutory compliance', pattern: /\b(licen[cs]e|permit|insurance|hse|itf|pencom|pension|nsitf|professional|safety)\b/i },
];

const STOP_WORDS = new Set(['the', 'and', 'for', 'with', 'from', 'your', 'that', 'this', 'document', 'evidence', 'copy', 'valid', 'current', 'required', 'must', 'where', 'applicable']);

export function isAcceptedDocument(file) {
  return Boolean(file && ACCEPTED_MIME_TYPES.has(file.type) && Number(file.size) <= 10 * 1024 * 1024);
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

function documentGroup(value) {
  return CORE_DOCUMENT_GROUPS.find((group) => group.pattern.test(String(value || '')))?.key || null;
}

function words(value) {
  return String(value || '')
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[^a-z0-9]+/g, ' ')
    .split(/\s+/)
    .filter((word) => word.length > 2 && !STOP_WORDS.has(word));
}

/**
 * A transparent, explainable supplier-preparation score. It is not a tender
 * eligibility decision and intentionally rewards a checklist only when one
 * has actually been entered from a buyer's source notice.
 */
export function calculateReadiness(profile = {}, documents = [], checklists = [], todayISO = new Date().toISOString().slice(0, 10)) {
  const profileFields = [
    ['Business name', profile.name],
    ['Registration reference', profile.registrationRef],
    ['Goods / services', profile.offering],
    ['Sector', profile.sector],
    ['Country', profile.country],
  ];
  const missingProfile = profileFields.filter(([, value]) => !String(value || '').trim()).map(([label]) => label);
  const profileScore = Math.round(((profileFields.length - missingProfile.length) / profileFields.length) * 20);

  const documentStatuses = documents.map((doc) => ({ doc, status: getExpiryInfo(doc, todayISO) }));
  const missingEvidence = [];
  let evidenceScore = 0;
  for (const group of CORE_DOCUMENT_GROUPS) {
    const matches = documentStatuses.filter(({ doc }) => documentGroup(`${doc.category || ''} ${doc.name || ''}`) === group.key);
    const usable = matches.find(({ status }) => status.key === 'current' || status.key === 'warn' || status.key === 'unknown');
    if (!usable) {
      missingEvidence.push(group.label);
      continue;
    }
    evidenceScore += usable.status.key === 'unknown' ? 4.5 : usable.status.key === 'warn' ? 7 : 9;
  }

  const freshnessPoints = documentStatuses.reduce((sum, item) => {
    if (item.status.key === 'current') return sum + 1;
    if (item.status.key === 'warn') return sum + 0.7;
    if (item.status.key === 'unknown') return sum + 0.4;
    return sum;
  }, 0);
  const freshnessScore = documentStatuses.length
    ? Math.round((freshnessPoints / documentStatuses.length) * 20)
    : 0;

  const checklistRows = checklists.flatMap((checklist) => checklist.requirements || []);
  const mandatoryChecklistRows = checklistRows.filter((requirement) => requirement.isMandatory !== false);
  const optionalChecklistRows = checklistRows.filter((requirement) => requirement.isMandatory === false);
  let checklistScore = 0;
  const checklistGaps = [];
  const optionalChecklistGaps = [];
  if (checklists.length) {
    const weighted = mandatoryChecklistRows.map((requirement) => {
      if (requirement.manualOverrideStatus === 'Matched') return 1;
      if (requirement.manualOverrideStatus === 'Expiring soon') return 0.7;
      if (requirement.manualOverrideStatus === 'Needs manual review') return 0.4;
      if (requirement.manualOverrideStatus === 'Insufficient information') return 0.2;
      if (requirement.manualOverrideStatus === 'Expired' || requirement.manualOverrideStatus === 'Missing') return 0;

      const doc = documents.find((item) => item.id === requirement.documentId);
      if (!doc) return 0;
      const status = getExpiryInfo(doc, todayISO).key;
      // A linked, in-date file is only a candidate until a person reviews its
      // contents and buyer conditions. It must not score as Matched.
      if (status === 'current') return 0.4;
      if (status === 'warn') return 0.25;
      if (status === 'unknown') return 0.2;
      return 0;
    });
    checklistScore = mandatoryChecklistRows.length
      ? Math.round((weighted.reduce((sum, value) => sum + value, 0) / mandatoryChecklistRows.length) * 15)
      : 0;

    checklists.forEach((checklist) => {
      (checklist.requirements || []).forEach((requirement) => {
        const doc = documents.find((item) => item.id === requirement.documentId);
        const expiry = doc ? getExpiryInfo(doc, todayISO).key : 'missing';
        const automaticStatus = expiry === 'missing' ? 'Missing'
          : expiry === 'expired' ? 'Expired'
          : expiry === 'warn' ? 'Expiring soon'
          : expiry === 'unknown' ? 'Insufficient information'
          : 'Needs manual review';
        const status = requirement.manualOverrideStatus || automaticStatus;
        const gap = {
          buyer: checklist.buyer,
          opportunity: checklist.opportunity,
          requirement: requirement.label,
          status,
          mandatory: requirement.isMandatory !== false,
          reason: requirement.manualOverrideReason || (
            status === 'Missing' ? 'No document is linked.' :
            status === 'Expired' ? 'The linked document has expired.' :
            status === 'Expiring soon' ? 'The linked document is within the expiry warning window.' :
            status === 'Insufficient information' ? 'The expiry date or required details are missing.' :
            'A person must review the document contents and buyer-specific conditions.'
          ),
        };
        if (status !== 'Matched') {
          if (requirement.isMandatory === false) optionalChecklistGaps.push(gap);
          else checklistGaps.push(gap);
        }
      });
    });
  }

  const expired = documentStatuses.filter(({ status }) => status.key === 'expired').map(({ doc }) => doc.name);
  const expiring = documentStatuses.filter(({ status }) => status.key === 'warn').map(({ doc }) => doc.name);
  const unknownExpiry = documentStatuses.filter(({ status }) => status.key === 'unknown').map(({ doc }) => doc.name);
  const includeChecklist = checklists.length > 0;
  const possible = 85 + (includeChecklist ? 15 : 0);
  const score = Math.max(0, Math.min(100, Math.round((profileScore + evidenceScore + freshnessScore + (includeChecklist ? checklistScore : 0)) / possible * 100)));
  const band = score >= 85 ? 'Strong foundation' : score >= 65 ? 'Developing' : score >= 40 ? 'Needs attention' : 'Getting started';

  const actions = [];
  if (missingProfile.length) actions.push(`Complete supplier profile: ${missingProfile.join(', ')}.`);
  if (missingEvidence.length) actions.push(`Add core evidence: ${missingEvidence.join(', ')}.`);
  if (expired.length) actions.push(`Renew expired documents: ${expired.slice(0, 3).join(', ')}.`);
  if (expiring.length) actions.push(`Plan renewals within 30 days: ${expiring.slice(0, 3).join(', ')}.`);
  if (unknownExpiry.length) actions.push(`Record expiry dates or mark documents as non-expiring: ${unknownExpiry.slice(0, 3).join(', ')}.`);
  if (checklistGaps.length) actions.push(`Resolve ${checklistGaps.length} buyer-checklist gap(s) before preparing a submission.`);
  if (!checklists.length) actions.push('Create a checklist from a buyer’s current notice to calculate opportunity-specific readiness.');

  return {
    score,
    band,
    profileScore,
    evidenceScore,
    freshnessScore,
    checklistScore: includeChecklist ? checklistScore : null,
    missingProfile,
    missingEvidence,
    expired,
    expiring,
    unknownExpiry,
    checklistGaps,
    optionalChecklistGaps,
    checklistCompletions: checklists.map((checklist) => {
      const rules = normalizeChecklistCompletionRules(checklist.completionRules || {});
      return {
        buyer: checklist.buyer || '', opportunity: checklist.opportunity || '',
        ...evaluateChecklistCompletion(checklist.requirements || [], rules, (requirement) => {
          if (requirement.manualOverrideStatus) return requirement.manualOverrideStatus;
          const doc = documents.find((item) => item.id === requirement.documentId);
          if (!doc) return 'Missing';
          const expiry = getExpiryInfo(doc, todayISO).key;
          return expiry === 'expired' ? 'Expired' : expiry === 'warn' ? 'Expiring soon' : expiry === 'unknown' ? 'Insufficient information' : 'Needs manual review';
        }),
      };
    }),
    mandatoryChecklistCount: mandatoryChecklistRows.length,
    optionalChecklistCount: optionalChecklistRows.length,
    actions,
    components: {
      profile: { score: profileScore, possible: 20 },
      coreEvidence: { score: evidenceScore, possible: 45 },
      documentFreshness: { score: freshnessScore, possible: 20 },
      buyerChecklists: includeChecklist ? { score: checklistScore, possible: 15 } : null,
    },
  };
}

export function suggestDocumentMatches(requirement, documents = [], todayISO = new Date().toISOString().slice(0, 10)) {
  const requirementText = String(requirement || '');
  const requirementWords = new Set(words(requirementText));
  const requirementGroup = documentGroup(requirementText);
  return documents.map((doc) => {
    const docText = [doc.name, doc.category, doc.issuer, doc.note].filter(Boolean).join(' ');
    const docWords = new Set(words(docText));
    const overlap = [...requirementWords].filter((word) => docWords.has(word)).length;
    const lexical = requirementWords.size ? overlap / requirementWords.size : 0;
    const matchedGroup = requirementGroup && documentGroup(`${doc.category || ''} ${doc.name || ''}`) === requirementGroup;
    const status = getExpiryInfo(doc, todayISO);
    let score = Math.round(lexical * 35) + (matchedGroup ? 55 : 0);
    if (status.key === 'current') score += 10;
    else if (status.key === 'warn') score += 4;
    else if (status.key === 'unknown') score -= 8;
    else score -= 35;
    score = Math.max(0, Math.min(100, score));
    const reason = matchedGroup
      ? `Matches the ${CORE_DOCUMENT_GROUPS.find((group) => group.key === requirementGroup).label.toLowerCase()} category`
      : overlap
        ? `Shares ${overlap} requirement keyword(s)`
        : 'No strong category or keyword match';
    return { document: doc, score, reason, expiryKey: status.key };
  }).filter((match) => match.score > 0 && match.expiryKey !== 'expired')
    .sort((a, b) => b.score - a.score || String(a.document.name).localeCompare(String(b.document.name)));
}

export function buildAssistantResponse(question, profile = {}, documents = [], checklists = [], todayISO = new Date().toISOString().slice(0, 10)) {
  const readiness = calculateReadiness(profile, documents, checklists, todayISO);
  const query = String(question || '').toLowerCase();
  const urgent = documents.map((doc) => ({ doc, status: getExpiryInfo(doc, todayISO) }))
    .filter(({ status }) => status.key === 'expired' || status.key === 'warn')
    .sort((a, b) => a.status.key === 'expired' ? -1 : b.status.key === 'expired' ? 1 : 0);
  const lines = [`Supplier readiness: ${readiness.score}/100 — ${readiness.band}.`];

  if (/expir|renew|valid|date/.test(query)) {
    lines.push(urgent.length
      ? `Renewal watch: ${urgent.map(({ doc, status }) => `${doc.name} (${status.label.toLowerCase()})`).join('; ')}.`
      : 'No expired or 30-day renewal warnings were found in the dates currently recorded.');
    const unknown = documents.filter((doc) => getExpiryInfo(doc, todayISO).key === 'unknown');
    if (unknown.length) lines.push(`${unknown.length} document(s) have no usable expiry date. Check the source file and record the date where applicable.`);
  } else if (/match|requirement|tender|buyer|prequal|checklist/.test(query)) {
    const gaps = readiness.checklistGaps.slice(0, 6);
    lines.push(gaps.length
      ? `Priority checklist gaps: ${gaps.map((gap) => `${gap.buyer}: ${gap.requirement}`).join('; ')}.`
      : checklists.length
        ? 'No missing, expired or date-unknown mapped evidence was detected in the saved checklists. Review the original notice and inspect every mapped file manually.'
        : 'No buyer-specific checklist exists yet. Add the buyer’s current notice and requirements before treating any match as relevant.');
  } else {
    lines.push('Recommended next steps:');
    readiness.actions.slice(0, 5).forEach((action, index) => lines.push(`${index + 1}. ${action}`));
  }

  lines.push('I only analyse the profile, document metadata and checklists saved in this workspace. A category match is a suggestion, not proof that a document satisfies a buyer. ProofPort does not authenticate files or determine legal/tender eligibility.');
  return lines.join('\n');
}
