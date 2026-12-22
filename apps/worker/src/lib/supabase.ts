import type { Database } from '@dha/supabase';
import { createClient } from '@supabase/supabase-js';
import { AppState } from 'react-native';

import { env } from './env';
import { secureStorage } from './secureStorage';
import { withLogoutTimeout } from './timeoutFetch';

// Only the public URL and the anon/publishable key are ever used here. RLS and the RPCs decide access;
// never put the service-role key in this app.
export const supabase = createClient<Database>(
  env.supabaseUrl || 'http://localhost.invalid',
  env.supabaseAnonKey || 'missing-key',
  {
    auth: {
      storage: secureStorage,
      autoRefreshToken: true,
      persistSession: true,
      detectSessionInUrl: false, // phone OTP codes, no deep-link sessions
    },
    global: { fetch: withLogoutTimeout((input, init) => fetch(input, init)) },
  },
);

// Where the client keeps the session (the library builds this name from the project address and does not offer it publicly).
const sessionKey = (supabase as unknown as { storageKey: string }).storageKey;

/** When the saved session ends, in seconds; null when there is none. Reads the phone only, so it never waits for the network. */
export async function savedSessionEndsAt(): Promise<number | null> {
  const raw = await secureStorage.getItem(sessionKey);
  const endsAt = raw ? (JSON.parse(raw) as { expires_at?: unknown } | null)?.expires_at : null;
  return typeof endsAt === 'number' ? endsAt : null;
}

/** Deletes the saved session from the phone without the server (lib/signOut.ts). */
export function forgetSavedSession(): Promise<void> {
  return secureStorage.removeItem(sessionKey);
}

// Refresh tokens only while the app is in the foreground.
AppState.addEventListener('change', (state) => {
  if (state === 'active') void supabase.auth.startAutoRefresh();
  else void supabase.auth.stopAutoRefresh();
});
