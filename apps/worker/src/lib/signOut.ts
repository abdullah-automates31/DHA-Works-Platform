import { unregisterThisDevice } from '@/features/push/device';

import { endSession, type SignOutScope } from './endSession';
import { forgetSavedSession, savedSessionEndsAt, supabase } from './supabase';

/**
 * Sign out on this phone. The push token is removed first, while the session can still call the server. Only this phone is signed
 * out unless `scope: 'global'` asks for every phone of the account. Offline or slow, it still ends signed out and never throws.
 * Cached photos and a waiting error report are cleared where the app hears SIGNED_OUT (lib/auth.tsx).
 */
export async function signOut({ scope = 'local' }: { scope?: SignOutScope } = {}): Promise<void> {
  await endSession(
    {
      unregisterPush: unregisterThisDevice,
      sessionEndsAt: savedSessionEndsAt,
      signOut: (where) => supabase.auth.signOut({ scope: where }),
      forgetSession: forgetSavedSession,
    },
    scope,
  );
}
