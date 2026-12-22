export const LOGOUT_TIMEOUT_MS = 5000;

type Fetch = typeof globalThis.fetch;

/**
 * fetch with a time limit on the sign-out call only. React Native's fetch never gives up by itself, so on a dead connection
 * "Sign out" would wait for ever; when the call is stopped the auth client still clears the session on the phone.
 */
export function withLogoutTimeout(fetch: Fetch, ms: number = LOGOUT_TIMEOUT_MS): Fetch {
  return async (input, init) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    if (!url.includes('/auth/v1/logout')) return fetch(input, init);
    const stop = new AbortController();
    const timer = setTimeout(() => stop.abort(), ms);
    try {
      return await fetch(input, { ...init, signal: stop.signal });
    } finally {
      clearTimeout(timer);
    }
  };
}
