// Accepting a job: one call to accept_job (claim-and-lock, migration 0031), with every refusal turned into a friendly
// message. Injectable client so the behaviour can be unit tested. Raw server text is never shown.
import type { AcceptJobArgs, ReviseQuoteArgs } from './rules.ts';
import { isNetworkError } from '../../lib/networkError.ts';

export type ClaimErrorKey =
  | 'quote.errors.notAvailable'
  | 'quote.errors.expired'
  | 'quote.errors.rejected'
  | 'quote.errors.total'
  | 'quote.errors.network'
  | 'quote.errors.alreadyChanged'
  | 'quote.errors.decided'
  | 'quote.errors.visit'
  | 'quote.errors.visitPassed'
  | 'quote.errors.visitNone'
  | 'quote.errors.arrivalNeeded'
  | 'quote.errors.arrivalInvalid'
  | 'quote.errors.busy'
  | 'quote.errors.busyEta'
  | 'quote.errors.busyEtaFirst'
  | 'quote.errors.duesOverdue'
  | 'quote.errors.tooMany'
  | 'quote.errors.alreadySent'
  | 'quote.errors.generic';

type Err = { name?: string; message?: string; details?: string | null } | null | undefined;

export function claimErrorKey(error: Err): ClaimErrorKey {
  const text = `${error?.name ?? ''} ${error?.message ?? ''} ${error?.details ?? ''}`.toLowerCase();
  if (text.includes('finish the job you have started')) return 'quote.errors.busy'; // old paths refuse a busy worker (0056)
  if (text.includes('on your other quote first')) return 'quote.errors.busyEtaFirst'; // one unanswered quote at a time (0057)
  if (text.includes('tell the customer how long') || text.includes('time left on your current job')) return 'quote.errors.busyEta'; // 0057
  if (text.includes('until your overdue dha dues are paid')) return 'quote.errors.duesOverdue'; // 0142, switched off by default
  if (text.includes('quotes waiting for an answer')) return 'quote.errors.tooMany'; // five unanswered quotes at a time (0147)
  if (text.includes('you already sent a quote on it')) return 'quote.errors.alreadySent'; // another price for the same job (0147)
  if (text.includes('did not accept your quote')) return 'quote.errors.rejected';
  if (text.includes('already changed this quote')) return 'quote.errors.alreadyChanged';
  if (text.includes('already decided on your quote')) return 'quote.errors.decided';
  if (text.includes('already passed')) return 'quote.errors.visitPassed'; // the customer's time is over (0059)
  if (text.includes('choose the time you will arrive')) return 'quote.errors.arrivalNeeded'; // a job with a day needs the worker's time (0085)
  if (text.includes('you declined this job')) return 'quote.errors.notAvailable'; // declined after the customer asked for another time (0085)
  if (text.includes('the time must be on the day') || text.includes('choose a time between') || text.includes('at least 30 minutes')) return 'quote.errors.arrivalInvalid'; // 0085
  if (text.includes('has no visiting time')) return 'quote.errors.visitNone'; // a busy worker and an old job with no time (0059)
  if (text.includes('the visit') || text.includes('when you will come') || text.includes('day and time you will visit')) return 'quote.errors.visit';
  if (text.includes('has expired')) return 'quote.errors.expired';
  if (text.includes('not available') || text.includes('not approved') || text.includes('suspended')) {
    return 'quote.errors.notAvailable';
  }
  if (text.includes('enter a price') || text.includes('cannot be negative') || text.includes('quotes_total_positive')) {
    return 'quote.errors.total';
  }
  if (isNetworkError(error)) return 'quote.errors.network';
  return 'quote.errors.generic';
}

export type ClaimClient = {
  acceptJob(args: AcceptJobArgs): PromiseLike<{ error: Err }>;
};

/** ok = the job is now locked to this worker and waits for the customer to accept the price (0043). */
export type ClaimResult = { ok: true } | { ok: false; key: ClaimErrorKey };

export async function claimJob(client: ClaimClient, args: AcceptJobArgs): Promise<ClaimResult> {
  try {
    const { error } = await client.acceptJob(args);
    return error ? { ok: false, key: claimErrorKey(error) } : { ok: true };
  } catch (thrown) {
    return { ok: false, key: isNetworkError(thrown) ? 'quote.errors.network' : 'quote.errors.generic' };
  }
}

export type ReviseClient = {
  reviseQuote(args: ReviseQuoteArgs): PromiseLike<{ error: Err }>;
};

/** ok = the quote now shows the new price and window, and the customer was notified (0044). */
export async function reviseQuote(client: ReviseClient, args: ReviseQuoteArgs): Promise<ClaimResult> {
  try {
    const { error } = await client.reviseQuote(args);
    return error ? { ok: false, key: claimErrorKey(error) } : { ok: true };
  } catch (thrown) {
    return { ok: false, key: isNetworkError(thrown) ? 'quote.errors.network' : 'quote.errors.generic' };
  }
}
