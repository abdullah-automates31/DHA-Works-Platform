import type { Session } from '@supabase/supabase-js';
import { Image } from 'expo-image';
import { createContext, useContext, useEffect, useMemo, useState } from 'react';

import { isSessionGone } from '@/features/auth/errors';
import { env } from './env';
import { clearPendingError } from './errorLog';
import { supabase } from './supabase';

type AuthState = {
  /** false until the stored session has been read from the device */
  ready: boolean;
  session: Session | null;
};

const AuthContext = createContext<AuthState>({ ready: false, session: null });

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [state, setState] = useState<AuthState>({ ready: !env.isConfigured, session: null });

  useEffect(() => {
    if (!env.isConfigured) return;
    let active = true;

    // The listener only stores the session; no Supabase calls inside it (they can deadlock the auth lock).
    const { data: listener } = supabase.auth.onAuthStateChange((event, session) => {
      // Cached private photos must not outlive the sign-in on a shared phone (images are cached by file path).
      if (event === 'SIGNED_OUT') {
        void Image.clearDiskCache().catch(() => false);
        void Image.clearMemoryCache().catch(() => false);
        void clearPendingError(); // it would be sent under the next person's name
      }
      if (active) setState({ ready: true, session });
    });
    void supabase.auth.getSession().then(({ data }) => {
      if (active) setState((prev) => (prev.ready ? prev : { ready: true, session: data.session }));
      if (!data.session) return;
      // The stored token can outlive its account (user deleted, database reset): ask the server, and sign out if so.
      void supabase.auth.getUser().then(({ error }) => {
        if (active && isSessionGone(error)) void supabase.auth.signOut({ scope: 'local' });
      });
    });

    return () => {
      active = false;
      listener.subscription.unsubscribe();
    };
  }, []);

  const value = useMemo(() => state, [state]);
  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthState {
  return useContext(AuthContext);
}
