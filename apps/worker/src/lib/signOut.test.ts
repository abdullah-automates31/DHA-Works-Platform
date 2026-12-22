import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { endSession, type SignOutClient, type SignOutScope } from './endSession.ts';
import { withLogoutTimeout } from './timeoutFetch.ts';

const NOW = 1_800_000_000_000;
const VALID = NOW / 1000 + 3000;

function fake(over: Partial<SignOutClient> = {}) {
  const calls: string[] = [];
  const client: SignOutClient = {
    unregisterPush: async () => { calls.push('push'); },
    sessionEndsAt: async () => VALID,
    signOut: async (scope: SignOutScope) => { calls.push(`signOut:${scope}`); return { error: null }; },
    forgetSession: async () => { calls.push('forget'); },
    ...over,
  };
  return { client, calls };
}

test('the push token goes first, while the session can still call the server', async () => {
  let ended = false;
  const { client, calls } = fake({
    unregisterPush: async () => {
      await new Promise((r) => setTimeout(r, 5));
      assert.equal(ended, false);
      calls.push('push');
    },
    signOut: async (scope) => { ended = true; calls.push(`signOut:${scope}`); return { error: null }; },
  });
  await endSession(client, 'local', NOW);
  assert.deepEqual(calls, ['push', 'signOut:local']);
});

test('only this phone by default; every phone only when asked', async () => {
  const all = fake();
  await endSession(all.client, 'global', NOW);
  assert.deepEqual(all.calls, ['push', 'signOut:global']);
  assert.match(readFileSync(new URL('./signOut.ts', import.meta.url), 'utf8'), /scope = 'local'/);
});

test('signs out also when the push call fails or never answers', async () => {
  for (const unregisterPush of [() => Promise.reject(new Error('offline')), () => new Promise<void>(() => undefined)]) {
    const { client, calls } = fake({ unregisterPush });
    await endSession(client, 'local', NOW, 5);
    assert.deepEqual(calls, ['signOut:local']);
  }
});

test('offline: a refused or throwing sign-out still leaves no session on the phone', async () => {
  for (const fail of [async () => ({ error: new Error('x') }), async () => { throw new Error('x'); }]) {
    let first = true;
    const { client, calls } = fake({
      signOut: async (scope) => {
        calls.push(`signOut:${scope}`);
        if (!first) return { error: null };
        first = false;
        return fail();
      },
    });
    await endSession(client, 'global', NOW);
    assert.deepEqual(calls, ['push', 'signOut:global', 'forget', 'signOut:local']);
  }
});

test('an expired or unreadable session is deleted from the phone without waiting for the server', async () => {
  for (const sessionEndsAt of [async () => NOW / 1000 - 10, async () => NOW / 1000 + 60, async () => null, () => Promise.reject(new Error('bad json'))]) {
    const { client, calls } = fake({ sessionEndsAt });
    await endSession(client, 'local', NOW);
    assert.deepEqual(calls, ['push', 'forget', 'signOut:local']);
  }
});

test('never throws, whatever fails', async () => {
  const no = () => Promise.reject(new Error('no'));
  await endSession({ unregisterPush: no, sessionEndsAt: no, signOut: no, forgetSession: no }, 'local', NOW);
});

test('the sign-out call stops after its time limit; no other call gets one', async () => {
  const signals: (AbortSignal | null | undefined)[] = [];
  const hanging = ((_url: string, init?: RequestInit) => {
    signals.push(init?.signal);
    return new Promise((_, reject) => init?.signal?.addEventListener('abort', () => reject(new DOMException('Aborted', 'AbortError'))));
  }) as unknown as typeof fetch;
  const limited = withLogoutTimeout(hanging, 5);
  await assert.rejects(limited('https://x.supabase.co/auth/v1/logout?scope=local', { method: 'POST' }), { name: 'AbortError' });
  void limited('https://x.supabase.co/storage/v1/object/job-media/a.jpg', { method: 'POST' });
  assert.ok(signals[0]);
  assert.equal(signals[1], undefined, 'a slow photo upload is never cut off');
});

test('what the last person left is cleared when the session ends, however it ends', () => {
  const auth = readFileSync(new URL('./auth.tsx', import.meta.url), 'utf8');
  const handler = auth.slice(auth.indexOf("event === 'SIGNED_OUT'"), auth.indexOf('if (active) setState'));
  for (const call of ['Image.clearDiskCache()', 'Image.clearMemoryCache()', 'clearPendingError()']) assert.ok(handler.includes(call), call);
});
