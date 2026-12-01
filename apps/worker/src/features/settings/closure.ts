// Close my account (migration 0090): the worker's request to DHA, withdrawing it, and how the answer is shown.
// Pure and unit tested. The database decides everything (who may ask, how often, what blocks the closure); this file only
// checks the text the worker typed and words the refusals.

export const REASON_MIN = 5;
export const REASON_MAX = 500;

type Err = { name?: string; code?: string; message?: string } | null;

export type ClosureErrorKey =
  | 'closure.errReason'
  | 'closure.errOpen'
  | 'closure.errLimit'
  | 'closure.errNothing'
  | 'settings.errors.network'
  | 'settings.errors.generic';

export function reasonState(reason: string): { ok: boolean; length: number } {
  const length = reason.trim().length;
  return { ok: length >= REASON_MIN && length <= REASON_MAX, length };
}

function keyFor(error: Err): ClosureErrorKey {
  const text = `${error?.name ?? ''} ${error?.message ?? ''}`.toLowerCase();
  if (text.includes('already asked to close')) return 'closure.errOpen';
  if (text.includes('asked 3 times')) return 'closure.errLimit';
  if (text.includes('no waiting closure request')) return 'closure.errNothing';
  if (text.includes('5 to 500')) return 'closure.errReason';
  if (text.includes('network') || text.includes('fetch') || error?.name === 'TypeError') return 'settings.errors.network';
  return 'settings.errors.generic';
}

export type ClosureClient = {
  submit(reason: string): PromiseLike<{ error: Err }>;
  withdraw(): PromiseLike<{ error: Err }>;
};

export async function sendClosureRequest(client: ClosureClient, reason: string): Promise<{ ok: true } | { ok: false; key: ClosureErrorKey }> {
  if (!reasonState(reason).ok) return { ok: false, key: 'closure.errReason' };
  try {
    const { error } = await client.submit(reason.trim());
    return error ? { ok: false, key: keyFor(error) } : { ok: true };
  } catch {
    return { ok: false, key: 'settings.errors.network' };
  }
}

export async function withdrawClosureRequest(client: ClosureClient): Promise<{ ok: true } | { ok: false; key: ClosureErrorKey }> {
  try {
    const { error } = await client.withdraw();
    return error ? { ok: false, key: keyFor(error) } : { ok: true };
  } catch {
    return { ok: false, key: 'settings.errors.network' };
  }
}

export type ClosureRequestView = { kind: string; status: string; body: string | null; reply: string | null; createdAt: string; decidedAt: string | null };

export type ClosureState =
  | { kind: 'none' }
  | { kind: 'waiting'; since: string; reason: string | null }
  | { kind: 'declined'; reply: string | null; on: string | null }
  | { kind: 'withdrawn' };

/** What the screen shows, from the worker's own requests (newest first): the latest closure request decides. */
export function closureState(requests: readonly ClosureRequestView[]): ClosureState {
  const latest = requests.find((r) => r.kind === 'deactivation');
  if (!latest) return { kind: 'none' };
  if (latest.status === 'open') return { kind: 'waiting', since: latest.createdAt, reason: latest.body };
  if (latest.status === 'rejected') return { kind: 'declined', reply: latest.reply, on: latest.decidedAt };
  if (latest.status === 'withdrawn') return { kind: 'withdrawn' };
  return { kind: 'none' };
}
