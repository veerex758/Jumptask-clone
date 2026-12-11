import test from 'node:test';
import assert from 'node:assert/strict';
import { extractGroqResponseText } from '../src/groq-response.js';

test('extracts the assistant message from a Groq chat completion', () => {
  assert.equal(
    extractGroqResponseText({ choices: [{ message: { role: 'assistant', content: '  Your tax document expires soon.  ' } }] }),
    'Your tax document expires soon.',
  );
});

test('extracts text parts when message content is structured', () => {
  assert.equal(
    extractGroqResponseText({ choices: [{ message: { content: [{ type: 'text', text: 'Review your profile.' }, { type: 'text', text: 'Add current evidence.' }] } }] }),
    'Review your profile.\nAdd current evidence.',
  );
});

test('returns empty text for missing or non-text completion content', () => {
  assert.equal(extractGroqResponseText(null), '');
  assert.equal(extractGroqResponseText({ choices: [] }), '');
  assert.equal(extractGroqResponseText({ choices: [{ message: { content: [{ type: 'image' }] } }] }), '');
});
