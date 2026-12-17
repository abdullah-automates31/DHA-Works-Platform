// Automatic error logging (worker-app audit, 18 Dec; migration 0126). Every error the app catches is sent to our own database
// (log_client_error), never to a third-party service (owner's rule). Pure so it can be unit tested; lib/errorLog.ts wires it to
// the phone and to Supabase.
//
// What is sent: the error text and stack, the screen path, app version, platform and build variant. Never what the worker typed.

export type ErrorKind = 'render' | 'js' | 'fatal';
export type ErrorEntry = {
  kind: ErrorKind;
  message: string;
  stack: string | null;
  route: string | null;
  version: string | null;
  platform: string;
  variant: string | null;
};
export type ErrorContext = { route?: string | null; version?: string | null; platform: string; variant?: string | null };

export const MESSAGE_MAX = 500;
export const STACK_MAX = 4000;
/** A fatal error is kept on the phone until the next start; the phone's secure store holds about 2 KB per value. */
export const PENDING_STACK_MAX = 1000;
/** At most this many errors are sent per app start (the database also limits: 30 an hour, the same message once per 10 minutes). */
export const SESSION_MAX = 20;

const KINDS: readonly ErrorKind[] = ['render', 'js', 'fatal'];

export function errorEntry(error: unknown, kind: ErrorKind, ctx: ErrorContext, componentStack?: string | null): ErrorEntry {
  const isError = error instanceof Error;
  const raw = isError ? `${error.name}: ${error.message}` : String(error ?? '');
  const message = raw.replace(/\s+/g, ' ').trim().slice(0, MESSAGE_MAX) || 'Unknown error';
  const parts = [isError ? error.stack : null, componentStack].filter((p): p is string => typeof p === 'string' && p.trim() !== '');
  const stack = parts.length ? parts.join('\n--\n').slice(0, STACK_MAX) : null;
  const route = ctx.route ? (ctx.route.split('?')[0] ?? '').slice(0, 200) || null : null;
  return { kind, message, stack, route, version: ctx.version ?? null, platform: ctx.platform, variant: ctx.variant ?? null };
}

/** Allows each message once per app start, and SESSION_MAX in all, so a crash loop sends little. */
export function createLimiter(max: number = SESSION_MAX): (message: string) => boolean {
  const seen = new Set<string>();
  return (message) => {
    if (seen.size >= max || seen.has(message)) return false;
    seen.add(message);
    return true;
  };
}

/** A fatal error as text small enough for the phone's secure store. */
export function toPending(entry: ErrorEntry): string {
  return JSON.stringify({ ...entry, stack: entry.stack ? entry.stack.slice(0, PENDING_STACK_MAX) : null });
}

/** Reads a stored fatal error back; anything odd is null (and gets thrown away). */
export function fromPending(raw: string | null): ErrorEntry | null {
  if (!raw) return null;
  try {
    const v = JSON.parse(raw) as Partial<ErrorEntry>;
    if (!v || typeof v.message !== 'string' || !KINDS.includes(v.kind as ErrorKind) || typeof v.platform !== 'string') return null;
    const text = (x: unknown) => (typeof x === 'string' ? x : null);
    return {
      kind: v.kind as ErrorKind,
      message: v.message.slice(0, MESSAGE_MAX) || 'Unknown error',
      stack: text(v.stack),
      route: text(v.route),
      version: text(v.version),
      platform: v.platform,
      variant: text(v.variant),
    };
  } catch {
    return null;
  }
}

type Err = { name?: string; message?: string } | null;
export type ErrorLogClient = {
  signedIn(): Promise<boolean>;
  log(entry: ErrorEntry): PromiseLike<{ error: Err }>;
};

/**
 * 'done' when the database has it (or refused it for good, so it is not tried again); 'later' when signed out or offline.
 * Never throws: error logging must never cause an error of its own.
 */
export async function sendErrorEntry(client: ErrorLogClient, entry: ErrorEntry): Promise<'done' | 'later'> {
  try {
    if (!(await client.signedIn())) return 'later';
    const { error } = await client.log(entry);
    if (!error) return 'done';
    const text = `${error.name ?? ''} ${error.message ?? ''}`.toLowerCase();
    if (text.includes('network') || text.includes('fetch') || error.name === 'TypeError' || text.includes('not signed in')) return 'later';
    return 'done';
  } catch {
    return 'later';
  }
}
