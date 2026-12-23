// Start job / Mark complete on W12. start_job and complete_job are the only places the state changes; this file
// only prepares the request and turns refusals into friendly messages. Injectable client for unit tests.
import { MAX_FILE_BYTES } from '../documents/files.ts';
import { isNetworkError } from '../../lib/networkError.ts';

export type ActionErrorKey =
  | 'myjobs.errors.cannotStart'
  | 'myjobs.errors.cannotComplete'
  | 'myjobs.errors.anotherInProgress'
  | 'myjobs.errors.customerCancel'
  | 'myjobs.errors.billRequired'
  | 'myjobs.errors.billType'
  | 'myjobs.errors.billSize'
  | 'myjobs.errors.billUpload'
  | 'myjobs.errors.billInvalid'
  | 'myjobs.errors.billNotAllowed'
  | 'myjobs.errors.network'
  | 'myjobs.errors.generic';

type Err = { name?: string; message?: string } | null | undefined;

export function actionErrorKey(error: Err): ActionErrorKey {
  const text = `${error?.name ?? ''} ${error?.message ?? ''}`.toLowerCase();
  if (text.includes('finish the job you have started') || text.includes('finish your current job')) return 'myjobs.errors.anotherInProgress'; // same customer and same day only (0058)
  if (text.includes('customer asked to cancel')) return 'myjobs.errors.customerCancel'; // staff decide first (0147)
  if (text.includes('this job cannot be started')) return 'myjobs.errors.cannotStart';
  if (text.includes('this job cannot be completed')) return 'myjobs.errors.cannotComplete';
  if (text.includes('upload the material bill')) return 'myjobs.errors.billRequired';
  if (text.includes('invalid bill path')) return 'myjobs.errors.billInvalid';
  if (text.includes('cannot take a bill') || text.includes('has no materials')) return 'myjobs.errors.billNotAllowed';
  if (isNetworkError(error)) return 'myjobs.errors.network';
  return 'myjobs.errors.generic';
}

// ---------------------------------------------------------------- the material bill (a photo)
const BILL_MIMES: Record<string, string> = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' };

export type BillCheck = { ok: true; extension: string } | { ok: false; key: 'myjobs.errors.billType' | 'myjobs.errors.billSize' | 'myjobs.errors.billUpload' };

/** A bill is a photo up to 5 MB (the job-media bucket limit). */
export function checkBill(mime: string | null | undefined, bytes: number): BillCheck {
  const extension = BILL_MIMES[(mime ?? '').toLowerCase()];
  if (!extension) return { ok: false, key: 'myjobs.errors.billType' };
  if (bytes <= 0) return { ok: false, key: 'myjobs.errors.billUpload' };
  if (bytes > MAX_FILE_BYTES) return { ok: false, key: 'myjobs.errors.billSize' };
  return { ok: true, extension };
}

/** "<worker id>/bill-<time>-<random>.<ext>": complete_job requires the first folder to be the worker's own id. */
export function buildBillPath(userId: string, extension: string, now: number, random: string): string {
  return `${userId}/bill-${now}-${random}.${extension}`;
}

// ---------------------------------------------------------------- the calls
export type ActionClient = {
  startJob(jobId: string): PromiseLike<{ error: Err }>;
  completeJob(jobId: string, billPath: string | null): PromiseLike<{ error: Err }>;
  attachBill(jobId: string, billPath: string): PromiseLike<{ error: Err }>;
  uploadBill(bytes: ArrayBuffer, mime: string, extension: string): PromiseLike<{ path: string | null; error: Err }>;
  deleteBill(path: string): PromiseLike<unknown>;
};

export type ActionResult = { ok: true } | { ok: false; key: ActionErrorKey };

async function guarded(run: () => Promise<ActionResult>): Promise<ActionResult> {
  try {
    return await run();
  } catch (thrown) {
    return { ok: false, key: isNetworkError(thrown) ? 'myjobs.errors.network' : 'myjobs.errors.generic' };
  }
}

export function startJob(client: ActionClient, jobId: string): Promise<ActionResult> {
  return guarded(async () => {
    const { error } = await client.startJob(jobId);
    return error ? { ok: false, key: actionErrorKey(error) } : { ok: true };
  });
}

export type Bill = { bytes: ArrayBuffer; mime: string };

/** Failures after which the same photo can simply be sent again: the server was not reached, or it gave no reason about the job or the photo. */
export function canResendBill(key: ActionErrorKey): boolean {
  return key === 'myjobs.errors.network' || key === 'myjobs.errors.billUpload' || key === 'myjobs.errors.generic';
}

/**
 * Checks and uploads the bill, then files it. When it could not be filed the upload is always removed again, whatever went wrong.
 * That is safe when the answer was lost and the bill may in fact be filed: storage refuses to delete a filed bill
 * (job_media_owner_delete, is_filed_bill), and a request that arrives after the delete is refused, because both functions check
 * that the photo exists. A clean-up that fails changes nothing for the worker.
 */
async function fileBill(client: ActionClient, bill: Bill, file: (path: string) => PromiseLike<{ error: Err }>): Promise<ActionResult> {
  const check = checkBill(bill.mime, bill.bytes.byteLength);
  if (!check.ok) return { ok: false, key: check.key };
  const uploaded = await client.uploadBill(bill.bytes, bill.mime.toLowerCase(), check.extension);
  if (uploaded.error || !uploaded.path) return { ok: false, key: isNetworkError(uploaded.error) ? 'myjobs.errors.network' : 'myjobs.errors.billUpload' };
  const path = uploaded.path;
  const filed = await guarded(async () => {
    const { error } = await file(path);
    return error ? { ok: false, key: actionErrorKey(error) } : { ok: true };
  });
  // Best effort and not waited for: on a dead connection the worker should read the message now, not after a second failure.
  if (!filed.ok) void (async () => client.deleteBill(path))().catch(() => undefined);
  return filed;
}

/**
 * Marks the job complete. When the accepted quote had materials, the bill photo is required: it is checked and
 * uploaded first, and removed again if the job could not be completed (see fileBill).
 */
export function completeJob(
  client: ActionClient,
  input: { jobId: string; materials: number; bill: Bill | null; billAttached?: boolean },
): Promise<ActionResult> {
  return guarded(async () => {
    // A bill attached earlier (attach_material_bill) counts: the photo is only needed here when none is on file.
    if (input.materials > 0 && !input.bill && !input.billAttached) return { ok: false, key: 'myjobs.errors.billRequired' };
    if (input.bill) return fileBill(client, input.bill, (path) => client.completeJob(input.jobId, path));
    const { error } = await client.completeJob(input.jobId, null);
    return error ? { ok: false, key: actionErrorKey(error) } : { ok: true };
  });
}

/**
 * Attaches (or replaces) the material bill photo any time until the job is completed; the customer sees it in view
 * quote. The photo is checked and uploaded first and removed again if it could not be filed (see fileBill).
 */
export function attachBill(client: ActionClient, input: { jobId: string; bill: Bill }): Promise<ActionResult> {
  return guarded(() => fileBill(client, input.bill, (path) => client.attachBill(input.jobId, path)));
}
