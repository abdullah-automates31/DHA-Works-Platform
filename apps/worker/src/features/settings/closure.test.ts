import assert from 'node:assert/strict';
import { test } from 'node:test';

import { closureState, reasonState, REASON_MAX, sendClosureRequest, withdrawClosureRequest, type ClosureClient } from './closure.ts';

function client(opts: { submitError?: { message?: string; name?: string } | null; withdrawError?: { message?: string } | null; throws?: boolean } = {}) {
  const calls: string[] = [];
  const c: ClosureClient = {
    submit: (reason) => {
      calls.push(`submit:${reason}`);
      if (opts.throws) return Promise.reject(new Error('boom'));
      return Promise.resolve({ error: opts.submitError ?? null });
    },
    withdraw: () => {
      calls.push('withdraw');
      return Promise.resolve({ error: opts.withdrawError ?? null });
    },
  };
  return { c, calls };
}

test('the reason is 5 to 500 characters after trimming', () => {
  assert.equal(reasonState('    ').ok, false);
  assert.equal(reasonState('abcd').ok, false);
  assert.equal(reasonState('  abcde  ').ok, true);
  assert.equal(reasonState('x'.repeat(REASON_MAX)).ok, true);
  assert.equal(reasonState('x'.repeat(REASON_MAX + 1)).ok, false);
});

test('a too-short reason never reaches the server', async () => {
  const { c, calls } = client();
  assert.deepEqual(await sendClosureRequest(c, 'no'), { ok: false, key: 'closure.errReason' });
  assert.deepEqual(calls, []);
});

test('a good request is sent trimmed', async () => {
  const { c, calls } = client();
  assert.deepEqual(await sendClosureRequest(c, '  Moving away  '), { ok: true });
  assert.deepEqual(calls, ['submit:Moving away']);
});

test('the database refusals get friendly messages', async () => {
  const open = client({ submitError: { message: 'you already asked to close your account; wait for DHA or withdraw it first' } });
  assert.deepEqual(await sendClosureRequest(open.c, 'Moving away'), { ok: false, key: 'closure.errOpen' });
  const limit = client({ submitError: { message: 'you asked 3 times this month; contact DHA support' } });
  assert.deepEqual(await sendClosureRequest(limit.c, 'Moving away'), { ok: false, key: 'closure.errLimit' });
  const odd = client({ submitError: { message: 'something else' } });
  assert.deepEqual(await sendClosureRequest(odd.c, 'Moving away'), { ok: false, key: 'settings.errors.generic' });
  const net = client({ submitError: { name: 'TypeError', message: 'Network request failed' } });
  assert.deepEqual(await sendClosureRequest(net.c, 'Moving away'), { ok: false, key: 'settings.errors.network' });
  assert.deepEqual(await sendClosureRequest(client({ throws: true }).c, 'Moving away'), { ok: false, key: 'settings.errors.network' });
});

test('withdrawing', async () => {
  const ok = client();
  assert.deepEqual(await withdrawClosureRequest(ok.c), { ok: true });
  assert.deepEqual(ok.calls, ['withdraw']);
  const none = client({ withdrawError: { message: 'there is no waiting closure request' } });
  assert.deepEqual(await withdrawClosureRequest(none.c), { ok: false, key: 'closure.errNothing' });
});

test('the screen state follows the newest closure request', () => {
  const base = { body: 'Moving', reply: null, createdAt: '2026-12-01T10:00:00Z', decidedAt: null };
  assert.deepEqual(closureState([]), { kind: 'none' });
  assert.deepEqual(closureState([{ ...base, kind: 'support', status: 'open' }]), { kind: 'none' });
  assert.deepEqual(closureState([{ ...base, kind: 'deactivation', status: 'open' }]), { kind: 'waiting', since: '2026-12-01T10:00:00Z', reason: 'Moving' });
  assert.deepEqual(
    closureState([{ ...base, kind: 'deactivation', status: 'rejected', reply: 'Finish your job', decidedAt: '2026-12-02T10:00:00Z' }]),
    { kind: 'declined', reply: 'Finish your job', on: '2026-12-02T10:00:00Z' },
  );
  assert.deepEqual(closureState([{ ...base, kind: 'deactivation', status: 'withdrawn' }]), { kind: 'withdrawn' });
  // newest first: an older declined request does not hide a newer waiting one
  assert.equal(closureState([{ ...base, kind: 'deactivation', status: 'open' }, { ...base, kind: 'deactivation', status: 'rejected' }]).kind, 'waiting');
  // an approved request means the account is closed, so the screen never shows it
  assert.deepEqual(closureState([{ ...base, kind: 'deactivation', status: 'approved' }]), { kind: 'none' });
});
