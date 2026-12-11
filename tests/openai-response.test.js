import test from 'node:test';
import assert from 'node:assert/strict';
import { extractResponseText } from '../src/openai-response.js';

test('prefers the Responses API output_text convenience field', () => {
  assert.equal(extractResponseText({ output_text: '  Supplier is missing tax evidence.  ' }), 'Supplier is missing tax evidence.');
});

test('extracts output_text blocks from nested Responses API items', () => {
  const payload = {
    output: [
      { type: 'message', content: [{ type: 'output_text', text: 'Complete the supplier profile.' }] },
      { type: 'message', content: [{ type: 'refusal', refusal: 'not applicable' }, { type: 'output_text', text: 'Then add current tax evidence.' }] },
    ],
  };
  assert.equal(extractResponseText(payload), 'Complete the supplier profile.\nThen add current tax evidence.');
});

test('returns an empty string for incomplete or non-text responses', () => {
  assert.equal(extractResponseText(null), '');
  assert.equal(extractResponseText({ output: [{ type: 'message', content: [{ type: 'image', text: 'ignored' }] }] }), '');
});
