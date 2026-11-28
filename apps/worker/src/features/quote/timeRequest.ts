// The customer asked for another arrival time (migration 0085). The worker answers: accept (the exact time, or any time
// inside the window), suggest another time, or decline to proceed. Pure mapping plus injectable calls, unit tested.
// Raw server text is never shown.
import { arrivalSlots, type ArrivalSlot } from './arrival.ts';

export type TimeRequest = {
  requestId: string;
  quoteId: string;
  jobId: string;
  round: number;
  from: string; // ISO: the time asked for, or the start of the window
  to: string | null; // ISO end of the window; null = one exact time
  currentStart: string | null; // the time now on the quote
};

type Row = {
  request_id: string;
  quote_id: string;
  job_id: string;
  round: number;
  window_from: string;
  window_to: string | null;
  current_start: string | null;
};

export function toTimeRequest(row: Row): TimeRequest {
  return {
    requestId: row.request_id,
    quoteId: row.quote_id,
    jobId: row.job_id,
    round: row.round,
    from: row.window_from,
    to: row.window_to,
    currentStart: row.current_start,
  };
}

/** The request waiting for this job, if any (the list is the worker's own; there is at most one per quote). */
export function requestForJob(rows: Row[] | null | undefined, jobId: string): TimeRequest | null {
  const row = (rows ?? []).find((r) => r.job_id === jobId);
  return row ? toTimeRequest(row) : null;
}

/** The times the worker may pick: inside the window for a window, none to pick for an exact time (accept it as asked). */
export function windowSlots(req: TimeRequest, date: string | null, now: Date): ArrivalSlot[] {
  return arrivalSlots(date, now, { from: req.from, to: req.to });
}

export type RespondErrorKey =
  | 'timeRequest.errors.gone'
  | 'timeRequest.errors.window'
  | 'timeRequest.errors.invalid'
  | 'timeRequest.errors.network'
  | 'timeRequest.errors.generic';

type Err = { name?: string; message?: string; details?: string | null } | null | undefined;

export function respondErrorKey(error: Err): RespondErrorKey {
  const text = `${error?.name ?? ''} ${error?.message ?? ''} ${error?.details ?? ''}`.toLowerCase();
  if (text.includes('already decided') || text.includes('request not found')) return 'timeRequest.errors.gone';
  if (text.includes('inside the window')) return 'timeRequest.errors.window';
  if (text.includes('the time must be on the day') || text.includes('choose a time') || text.includes('at least 30 minutes')) return 'timeRequest.errors.invalid';
  if (text.includes('network') || text.includes('fetch') || error?.name === 'TypeError') return 'timeRequest.errors.network';
  return 'timeRequest.errors.generic';
}

export type RespondAction = 'accept' | 'counter' | 'decline';

export type RespondClient = {
  respond(args: { p_request_id: string; p_action: RespondAction; p_time?: string }): PromiseLike<{ error: Err }>;
};

export type RespondResult = { ok: true } | { ok: false; key: RespondErrorKey };

/** accept (a time is needed only for a window), counter (a time is needed) or decline. */
export async function respondToRequest(client: RespondClient, requestId: string, action: RespondAction, time?: string | null): Promise<RespondResult> {
  try {
    const { error } = await client.respond({ p_request_id: requestId, p_action: action, ...(time ? { p_time: time } : {}) });
    return error ? { ok: false, key: respondErrorKey(error) } : { ok: true };
  } catch (thrown) {
    return { ok: false, key: thrown instanceof Error && thrown.name === 'TypeError' ? 'timeRequest.errors.network' : 'timeRequest.errors.generic' };
  }
}
