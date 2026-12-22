import assert from 'node:assert/strict';
import { test } from 'node:test';

import { cancelErrorKey } from '../features/cancel/rules.ts';
import { cashErrorKey, recordCash } from '../features/cash/rules.ts';
import { duesErrorKey } from '../features/dues/rules.ts';
import { actionErrorKey } from '../features/myjobs/actions.ts';
import { claimErrorKey } from '../features/quote/submit.ts';
import { isNetworkError } from './networkError.ts';

const named = (name: string, message = 'x') => Object.assign(new Error(message), { name });
// what React Native's fetch throws, and what the Supabase clients make of it
const UNREACHED = [
  new TypeError('Network request failed'),
  named('AbortError', 'Aborted'),
  named('TimeoutError'),
  named('AuthRetryableFetchError'),
  { message: 'TypeError: Network request failed', details: '', hint: '', code: '' },
  { message: 'AbortError: Aborted', code: '' },
  { name: 'StorageUnknownError', message: 'Network request failed' },
  { message: 'TypeError: fetch failed' },
  { message: 'The request timed out.' },
  { message: 'timeout' },
  { message: 'The network connection was lost.' },
  { message: 'The Internet connection appears to be offline.' },
  { message: '504 Gateway Time-out' },
];

test('a request that did not reach the server is a network problem', () => {
  for (const error of UNREACHED) assert.equal(isNetworkError(error), true, JSON.stringify(error));
});

test('an answer of the server is not, whatever its words are', () => {
  for (const error of [
    null,
    undefined,
    'network',
    {},
    { message: 'this job has expired' },
    { message: 'the visit must be in the future', code: 'P0001' },
    { message: 'canceling statement due to statement timeout', code: '57014' },
    { message: 'permission denied for table quotes', code: '42501' },
    { message: 'your session has expired' },
  ]) assert.equal(isNetworkError(error), false, JSON.stringify(error));
});

test('every form gives the same "could not reach the server" answer', () => {
  for (const error of UNREACHED as { name?: string; message: string }[]) {
    assert.equal(claimErrorKey(error), 'quote.errors.network', error.message);
    assert.equal(cashErrorKey(error), 'cash.errors.network');
    assert.equal(cancelErrorKey(error), 'cancel.errors.network');
    assert.equal(actionErrorKey(error), 'myjobs.errors.network');
    assert.equal(duesErrorKey(error), 'dues.errors.network');
  }
});

test('a thrown timeout is a network message too', async () => {
  const r = await recordCash({ recordCash: () => Promise.reject(named('AbortError')) }, 'j', 1, null);
  assert.deepEqual(r, { ok: false, key: 'cash.errors.network' });
});

test('the refusals of the database win over the network check', () => {
  assert.equal(cashErrorKey({ message: 'you already recorded the amount' }), 'cash.errors.alreadyRecorded');
  assert.equal(duesErrorKey('this transaction ID was already sent'), 'dues.errors.used');
});
