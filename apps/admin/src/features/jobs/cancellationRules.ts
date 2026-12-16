// Pure rules for the cancellation screens (unit tested): the confirmation shown after a decision and the wording around the note.

export type CancelDone = 'approved' | 'declined';

/** The `done` value from the address; anything else is ignored. */
export function parseDone(value: unknown): CancelDone | null {
  return value === 'approved' || value === 'declined' ? value : null;
}

/** A job code from the address (DW-2859), or null: only that shape is ever echoed back on the page. */
export function safeJobCode(value: unknown): string | null {
  return typeof value === 'string' && /^DW-\d{1,9}$/.test(value) ? value : null;
}

/** The confirmation under the page title. The decision leaves the "Waiting" list, so this is what tells staff it was saved. */
export function doneText(done: CancelDone, code: string | null): string {
  const job = code ? ` for ${code}` : '';
  return done === 'approved'
    ? `Approved${job}. The job is cancelled and both people have been told. Your note is saved as the reason (see All requests).`
    : `Declined${job}. The requester has been told your note and the job carries on. The note is saved (see All requests).`;
}

/** The label above the note box, the same on the list and on the job page. */
export const NOTE_LABEL = 'Note (needed to decline; the requester sees it)';

// Owner, 16 Dec: two buttons instead of a dropdown, and a reason for both decisions.
export const CANCEL_JOB = 'Cancel job';
export const CARRY_ON = 'Job carries on';
export const CANCEL_REASON_LABEL = 'Reason for cancelling (saved on the job)';
export const CARRY_ON_REASON_LABEL = 'Reason the job carries on (the requester sees it)';

/** What the saved note on a decided request is: the message the requester got (decline) or the reason kept on the cancelled job (approve). */
export function noteCaption(status: string, requesterName: string): string | null {
  if (status === 'declined') return `Note sent to ${requesterName}`;
  if (status === 'approved') return 'Reason kept on the job';
  return null;
}
