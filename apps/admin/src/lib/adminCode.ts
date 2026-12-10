import 'server-only'; // never a server action: only server code may ask for an emailed code
import { publicEnv } from './env.ts';
import { createClient } from './supabase/server.ts';

/** Asks the admin-2fa function to email a sign-in code to this session's admin. Returns the HTTP status (0 = no answer). */
export async function requestAdminCode(): Promise<number> {
  const supabase = await createClient();
  const { data } = await supabase.auth.getSession();
  const token = data.session?.access_token;
  if (!token) return 401;
  const { url, anonKey } = publicEnv();
  try {
    const res = await fetch(`${url}/functions/v1/admin-2fa`, {
      method: 'POST',
      headers: { authorization: `Bearer ${token}`, apikey: anonKey, 'content-type': 'application/json' },
      body: '{}',
      cache: 'no-store',
      signal: AbortSignal.timeout(15_000),
    });
    return res.status;
  } catch {
    return 0;
  }
}
