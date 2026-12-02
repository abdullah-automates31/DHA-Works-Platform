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
