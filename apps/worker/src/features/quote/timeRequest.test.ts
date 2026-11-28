import assert from 'node:assert/strict';
import { test } from 'node:test';

import { requestForJob, respondErrorKey, respondToRequest, toTimeRequest, windowSlots } from './timeRequest.ts';

const row = {
  request_id: 'r1',
  quote_id: 'q1',
  job_id: 'j1',
  round: 2,
  window_from: '2026-11-30T16:00:00+05:00',
  window_to: '2026-11-30T18:00:00+05:00',
  current_start: '2026-11-30T15:00:00+05:00',
};

test('a row becomes a request and the right one is found for a job', () => {
  assert.equal(toTimeRequest(row).requestId, 'r1');
  assert.equal(requestForJob([row], 'j1')?.round, 2);
  assert.equal(requestForJob([row], 'other'), null);
  assert.equal(requestForJob(null, 'j1'), null);
});

test('a window offers only the times inside it', () => {
  const req = toTimeRequest(row);
  const slots = windowSlots(req, '2026-11-30', new Date('2026-11-30T01:00:00Z'));
  assert.deepEqual(slots.map((s) => s.label), ['4 PM', '4:30 PM', '5 PM', '5:30 PM', '6 PM']);
});

test('refusals become friendly keys', () => {
  assert.equal(respondErrorKey({ message: 'the customer already decided on your quote' }), 'timeRequest.errors.gone');
  assert.equal(respondErrorKey({ message: 'request not found' }), 'timeRequest.errors.gone');
  assert.equal(respondErrorKey({ message: 'choose a time inside the window the customer asked for' }), 'timeRequest.errors.window');
  assert.equal(respondErrorKey({ message: 'choose a time between 08:00 and 21:00' }), 'timeRequest.errors.invalid');
  assert.equal(respondErrorKey({ name: 'TypeError', message: 'Network request failed' }), 'timeRequest.errors.network');
  assert.equal(respondErrorKey({ message: 'boom' }), 'timeRequest.errors.generic');
});

test('respond sends the action and only sends a time when there is one', async () => {
  const calls: unknown[] = [];
  const client = { respond: async (args: unknown) => { calls.push(args); return { error: null }; } };
  assert.deepEqual(await respondToRequest(client, 'r1', 'decline'), { ok: true });
  assert.deepEqual(await respondToRequest(client, 'r1', 'accept', '2026-11-30T17:00:00+05:00'), { ok: true });
  assert.deepEqual(calls, [
    { p_request_id: 'r1', p_action: 'decline' },
    { p_request_id: 'r1', p_action: 'accept', p_time: '2026-11-30T17:00:00+05:00' },
  ]);
});

test('a refused or thrown call is a friendly result, never raw text', async () => {
  const refused = { respond: async () => ({ error: { message: 'the customer already decided on your quote' } }) };
  assert.deepEqual(await respondToRequest(refused, 'r1', 'accept'), { ok: false, key: 'timeRequest.errors.gone' });
  const thrown = { respond: async () => { throw new TypeError('x'); } };
  assert.deepEqual(await respondToRequest(thrown, 'r1', 'accept'), { ok: false, key: 'timeRequest.errors.network' });
});
