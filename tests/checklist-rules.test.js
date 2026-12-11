import test from 'node:test';
import assert from 'node:assert/strict';
import { DEFAULT_CHECKLIST_COMPLETION_RULES, evaluateChecklistCompletion, normalizeChecklistCompletionRules } from '../src/checklist-rules.js';

test('defaults require every mandatory item and exclude optional items', () => {
  const result = evaluateChecklistCompletion([{isMandatory:true,status:'Matched'},{isMandatory:true,status:'Missing'},{isMandatory:false,status:'Matched'}]);
  assert.equal(result.totalRequirements, 2); assert.equal(result.completedRequirements, 1);
  assert.equal(result.percentage, 50); assert.equal(result.thresholdMet, false); assert.equal(result.excludedOptionalRequirements, 1);
});

test('optional requirements can be included in the progress denominator', () => {
  const result = evaluateChecklistCompletion([{isMandatory:true,status:'Matched'},{isMandatory:false,status:'Missing'}], {includeOptionalRequirements:true});
  assert.equal(result.totalRequirements, 2); assert.equal(result.percentage, 50); assert.equal(result.excludedOptionalRequirements, 0);
});

test('expiring soon counts only when explicitly enabled for planning', () => {
  const items = [{isMandatory:true,status:'Matched'},{isMandatory:true,status:'Expiring soon'}];
  assert.equal(evaluateChecklistCompletion(items).percentage, 50);
  const result = evaluateChecklistCompletion(items,{allowExpiringSoon:true});
  assert.equal(result.percentage,100); assert.equal(result.thresholdMet,true);
});

test('empty checklist never meets a threshold', () => {
  const result = evaluateChecklistCompletion([],{minimumCompletionPercent:1});
  assert.equal(result.totalRequirements,0); assert.equal(result.percentage,0); assert.equal(result.thresholdMet,false);
});

test('normalisation supports database names and rejects invalid percentages', () => {
  assert.deepEqual(normalizeChecklistCompletionRules({minimum_completion_percent:75,include_optional_requirements:true,allow_expiring_soon:true}),
    {minimumCompletionPercent:75,includeOptionalRequirements:true,allowExpiringSoon:true});
  assert.deepEqual(normalizeChecklistCompletionRules({minimumCompletionPercent:101,includeOptionalRequirements:'yes'}),DEFAULT_CHECKLIST_COMPLETION_RULES);
});

test('status callback supports derived status objects without mutating input', () => {
  const item={isMandatory:true,custom:'preserved'};
  assert.equal(evaluateChecklistCompletion([item],{},()=>({label:'Matched'})).percentage,100);
  assert.deepEqual(item,{isMandatory:true,custom:'preserved'});
});
