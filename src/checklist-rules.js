export const DEFAULT_CHECKLIST_COMPLETION_RULES = Object.freeze({
  minimumCompletionPercent: 100,
  includeOptionalRequirements: false,
  allowExpiringSoon: false,
});

/** Accept camelCase browser values or snake_case database columns. */
export function normalizeChecklistCompletionRules(input = {}) {
  const source = input && typeof input === 'object' && !Array.isArray(input) ? input : {};
  const rawPercent = source.minimumCompletionPercent ?? source.minimum_completion_percent;
  const parsedPercent = rawPercent === undefined || rawPercent === null || rawPercent === ''
    ? DEFAULT_CHECKLIST_COMPLETION_RULES.minimumCompletionPercent
    : Number(rawPercent);
  const minimumCompletionPercent = Number.isInteger(parsedPercent) && parsedPercent >= 1 && parsedPercent <= 100
    ? parsedPercent : DEFAULT_CHECKLIST_COMPLETION_RULES.minimumCompletionPercent;
  const optionalValue = source.includeOptionalRequirements ?? source.include_optional_requirements;
  const expiringValue = source.allowExpiringSoon ?? source.allow_expiring_soon;
  return {
    minimumCompletionPercent,
    includeOptionalRequirements: optionalValue === true,
    allowExpiringSoon: expiringValue === true,
  };
}

/** Expiring-soon evidence can count for planning only when explicitly enabled. */
export function evaluateChecklistCompletion(requirements = [], rules = {}, getStatus = (item) => item?.status || 'Missing') {
  const config = normalizeChecklistCompletionRules(rules);
  const all = Array.isArray(requirements) ? requirements : [];
  const mandatory = all.filter((item) => item?.isMandatory !== false);
  const optional = all.filter((item) => item?.isMandatory === false);
  const included = config.includeOptionalRequirements ? all : mandatory;
  let completedRequirements = 0;
  for (const requirement of included) {
    const rawStatus = getStatus(requirement);
    const status = typeof rawStatus === 'string' ? rawStatus : rawStatus?.label;
    if (status === 'Matched' || (config.allowExpiringSoon && status === 'Expiring soon')) completedRequirements += 1;
  }
  const totalRequirements = included.length;
  const percentage = totalRequirements ? Math.round((completedRequirements / totalRequirements) * 100) : 0;
  return {
    totalRequirements, completedRequirements, remainingRequirements: Math.max(0, totalRequirements - completedRequirements),
    percentage, minimumCompletionPercent: config.minimumCompletionPercent,
    thresholdMet: totalRequirements > 0 && percentage >= config.minimumCompletionPercent,
    includedOptionalRequirements: config.includeOptionalRequirements, allowExpiringSoon: config.allowExpiringSoon,
    excludedOptionalRequirements: config.includeOptionalRequirements ? 0 : optional.length,
    mandatoryRequirements: mandatory.length, optionalRequirements: optional.length,
  };
}
