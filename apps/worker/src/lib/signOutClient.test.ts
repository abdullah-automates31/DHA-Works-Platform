// lib/signOut.ts and lib/supabase.ts with the REAL Supabase client, a stand-in network and in-memory storage. It guards what the
// sign-out relies on inside that library (the name of the saved session, the SIGNED_OUT event), so an upgrade cannot break it quietly.
import assert from 'node:assert/strict';
import { test } from 'node:test';

import * as supabaseJs from '@supabase/supabase-js';

import { loadSource } from '../testing/hooks.ts';
import { createChunkedStorage } from './chunkedStorage.ts';
import * as endSession from './endSession.ts';
import * as timeoutFetch from './timeoutFetch.ts';

const part = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
const session = (secondsLeft: number) => {
  const expires_at = Math.floor(Date.now() / 1000) + secondsLeft;
  const access_token = `${part({ alg: 'HS256', typ: 'JWT' })}.${part({ sub: 'u1', exp: expires_at })}.c2ln`;
  return JSON.stringify({ access_token, refresh_token: 'r1', token_type: 'bearer', expires_in: 3600, expires_at, user: { id: 'u1' } });
};

for (const [name, secondsLeft, online] of [
  ['online', 3000, true],
  ['offline', 3000, false],
  ['offline with an expired session', -60, false],
] as const) {
  test(`signing out ${name}: no session is left and the app is told`, async (t) => {
    const map = new Map<string, string>();
    const secureStorage = createChunkedStorage({ getItem: async (k) => map.get(k) ?? null, setItem: async (k, v) => void map.set(k, v), removeItem: async (k) => void map.delete(k) });
    await secureStorage.setItem('sb-demo-auth-token', session(3000));
    const urls: string[] = [];
    t.mock.method(globalThis, 'fetch', async (input: string) => {
      urls.push(input);
      if (!online) throw new TypeError('Network request failed');
      return new Response(null, { status: 204 });
    });
    const lib = loadSource(new URL('./supabase.ts', import.meta.url), {
      '@supabase/supabase-js': supabaseJs,
      'react-native': { AppState: { addEventListener: () => undefined } },
      './env': { env: { supabaseUrl: 'https://demo.supabase.co', supabaseAnonKey: 'anon' } },
      './secureStorage': { secureStorage },
      './timeoutFetch': timeoutFetch,
    }) as { supabase: supabaseJs.SupabaseClient; savedSessionEndsAt: () => Promise<number | null> };
    const { signOut } = loadSource(new URL('./signOut.ts', import.meta.url), {
      '@/features/push/device': { unregisterThisDevice: async () => undefined },
      './endSession': endSession,
      './supabase': lib,
    }) as { signOut: (o?: { scope?: string }) => Promise<void> };

    const events: string[] = [];
    lib.supabase.auth.onAuthStateChange((event) => { events.push(event); });
    assert.ok((await lib.supabase.auth.getSession()).data.session, 'signed in to begin with');
    assert.ok(await lib.savedSessionEndsAt(), 'the saved session is found under the name the client uses');
    await secureStorage.setItem('sb-demo-auth-token', session(secondsLeft));

    const began = Date.now();
    await signOut();
    assert.ok(Date.now() - began < 2000, 'at once');
    assert.equal(map.size, 0, 'nothing is left on the phone');
    assert.ok(events.includes('SIGNED_OUT'));
    if (secondsLeft > 0) assert.ok(urls.some((u) => u.includes('/logout?scope=local')), 'only this phone');
    await lib.supabase.auth.stopAutoRefresh();
  });
}
