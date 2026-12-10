import assert from 'node:assert/strict';
import { test } from 'node:test';
import { afterAutoSend, CODE_PAGE_AUTO_SEND } from './codeRequest.ts';

test('an expired session is sent to the code page with the flag that emails a code', () => {
  assert.equal(CODE_PAGE_AUTO_SEND, '/signin/code?s=send');
});

test('after the automatic request the flag is dropped, so a refresh does not ask again', () => {
  assert.equal(afterAutoSend(200), '/signin/code');
  assert.equal(afterAutoSend(429), '/signin/code'); // a code went out less than a minute ago
  for (const s of [0, 401, 403, 500, 502]) assert.equal(afterAutoSend(s), '/signin/code?s=notsent');
});
