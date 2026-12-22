// Wires the pure error logging (features/crash/log.ts) to the phone and to Supabase (migration 0126).
//   * reportError: errors the app catches itself (the error screen).
//   * installGlobalErrorLogger: uncaught JavaScript errors. A fatal one closes the app before a network call can finish, so it is
//     written to the phone's secure store at once and sent by sendPendingError on the next start, after sign-in.
// Not covered: crashes in Android's own code (JavaScript never sees them).
import Constants from 'expo-constants';
import * as SecureStore from 'expo-secure-store';
import { Platform } from 'react-native';

import { createLimiter, errorEntry, fromPending, sendErrorEntry, toPending, type ErrorEntry, type ErrorKind, type ErrorLogClient } from '@/features/crash/log';

import { supabase } from './supabase';

const PENDING_KEY = 'dw_pending_error';
const development = typeof __DEV__ !== 'undefined' && __DEV__; // Metro: errors show on screen already, nothing is sent

let currentRoute: string | null = null;
/** The screen the worker is on, sent with an error so staff know where it happened. */
export function setCurrentRoute(path: string | null): void {
  currentRoute = path;
}

const allow = createLimiter();

const client: ErrorLogClient = {
  signedIn: async () => Boolean((await supabase.auth.getSession()).data.session),
  log: (e: ErrorEntry) =>
    supabase.rpc('log_client_error', {
      p_app: 'worker',
      p_kind: e.kind,
      p_message: e.message,
      p_stack: e.stack ?? undefined,
      p_route: e.route ?? undefined,
      p_version: e.version ?? undefined,
      p_platform: e.platform,
      p_variant: e.variant ?? undefined,
    }),
};

function entryFor(error: unknown, kind: ErrorKind, componentStack?: string | null): ErrorEntry {
  const variant = Constants.expoConfig?.extra?.appVariant;
  return errorEntry(
    error,
    kind,
    { route: currentRoute, version: Constants.expoConfig?.version ?? null, platform: Platform.OS, variant: typeof variant === 'string' ? variant : null },
    componentStack,
  );
}

export function reportError(error: unknown, kind: ErrorKind, componentStack?: string | null): void {
  if (development) return;
  try {
    const entry = entryFor(error, kind, componentStack);
    if (allow(entry.message)) void sendErrorEntry(client, entry);
  } catch {
    // never let logging throw
  }
}

let installed = false;
export function installGlobalErrorLogger(): void {
  const utils = (globalThis as { ErrorUtils?: { getGlobalHandler(): (e: unknown, fatal?: boolean) => void; setGlobalHandler(h: (e: unknown, fatal?: boolean) => void): void } }).ErrorUtils;
  if (installed || development || !utils) return;
  installed = true;
  const previous = utils.getGlobalHandler();
  utils.setGlobalHandler((error, isFatal) => {
    try {
      if (isFatal) SecureStore.setItem(PENDING_KEY, toPending(entryFor(error, 'fatal')));
      else reportError(error, 'js');
    } catch {
      // never let logging throw
    }
    previous(error, isFatal);
  });
}

/** Drops an error waiting to be sent: after a sign-out it would be logged under the next person who signs in on this phone. */
export async function clearPendingError(): Promise<void> {
  try {
    await SecureStore.deleteItemAsync(PENDING_KEY);
  } catch {
    // nothing to do
  }
}

/** Sends a fatal error kept from the last run; called once the worker is signed in. */
export async function sendPendingError(): Promise<void> {
  if (development) return;
  try {
    const raw = await SecureStore.getItemAsync(PENDING_KEY);
    if (!raw) return;
    const entry = fromPending(raw);
    if (!entry || (await sendErrorEntry(client, entry)) === 'done') await SecureStore.deleteItemAsync(PENDING_KEY);
  } catch {
    // tried again on the next start
  }
}
