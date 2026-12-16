// The hidden crash test (development builds only): tapping the Version row in Settings this many times, each tap
// within GAP_MS of the one before, crashes the screen on purpose so the error screen can be checked on a phone.
// Pure so it can be unit tested.

export const CRASH_TEST_TAPS = 7;
export const CRASH_TEST_GAP_MS = 1500;

/** The tap count after a tap at `now`; a pause longer than the gap starts again at 1. */
export function nextTapCount(count: number, lastAt: number | null, now: number): number {
  if (lastAt === null || now - lastAt > CRASH_TEST_GAP_MS) return 1;
  return count + 1;
}

/** Only a development build has the crash test; the production app never crashes on purpose. */
export function crashTestAllowed(appVariant: unknown): boolean {
  return appVariant === 'development';
}

// ---------------------------------------------------------------- report from the error screen (owner, 16 Dec)
// The error screen can send the problem to DHA staff without opening the app: it reuses the support message
// (submit_support_request, migration 0067), which staff see under Worker requests in the admin portal.
// The database still decides: a signed-in worker only, 3 open messages and 5 a day.

export const CRASH_REPORT_SUBJECT = 'App error report';
export const CRASH_NOTE_MAX = 400;
const BODY_MAX = 1000;
const ERROR_MAX = 400;

export type CrashReportInput = { note: string; error: unknown; version: string | null | undefined; platform: string };

/** The message staff read: what the worker wrote (optional), the error text and the app version, within 1000 characters. */
export function crashReport(input: CrashReportInput): { subject: string; body: string } {
  const note = input.note.trim().slice(0, CRASH_NOTE_MAX);
  const raw = input.error instanceof Error ? input.error.message : String(input.error ?? '');
  const errorText = (raw.trim() || 'Unknown error').replace(/\s+/g, ' ').slice(0, ERROR_MAX);
  const lines = [
    note ? `What I was doing: ${note}` : 'The worker added no note.',
    `Error: ${errorText}`,
    `App version ${input.version || 'unknown'} on ${input.platform}.`,
  ];
  return { subject: CRASH_REPORT_SUBJECT, body: lines.join('\n').slice(0, BODY_MAX) };
}

export type CrashSendResult = 'sent' | 'signedOut' | 'tooMany' | 'network' | 'failed';
type Err = { name?: string; message?: string } | null;
export type CrashReportClient = {
  signedIn(): Promise<boolean>;
  send(subject: string, body: string): PromiseLike<{ error: Err }>;
};

/** Sends the report; every failure becomes a plain outcome, because the error screen itself must never throw. */
export async function sendCrashReport(client: CrashReportClient, input: CrashReportInput): Promise<CrashSendResult> {
  try {
    if (!(await client.signedIn())) return 'signedOut';
    const { subject, body } = crashReport(input);
    const { error } = await client.send(subject, body);
    if (!error) return 'sent';
    const text = `${error.name ?? ''} ${error.message ?? ''}`.toLowerCase();
    if (text.includes('3 open messages') || text.includes('5 messages today')) return 'tooMany';
    if (text.includes('network') || text.includes('fetch') || error.name === 'TypeError') return 'network';
    return 'failed';
  } catch {
    return 'network';
  }
}
