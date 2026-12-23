// Worker requests (migration 0067): what admin_requests_list and admin_requests_counts return.
import { int, isUuid, obj, page, str } from '../../lib/json.ts';

export type Kind = 'support' | 'document' | 'name_change' | 'phone_change' | 'deactivation';
export type Status = 'open' | 'done' | 'approved' | 'rejected' | 'withdrawn';

export type RequestRow = {
  id: string; workerId: string; workerName: string; workerPhone: string; kind: Kind; status: Status;
  subject: string; body: string; docType: string | null; path: string | null; oldValue: string | null; newValue: string | null;
  reply: string | null; createdAt: string; decidedAt: string | null;
};

const KINDS: readonly string[] = ['support', 'document', 'name_change', 'phone_change', 'deactivation'];
const STATUSES: readonly string[] = ['open', 'done', 'approved', 'rejected', 'withdrawn'];

export function parseRequests(json: unknown) {
  return page<RequestRow>(json, (r) => {
    if (!isUuid(r.id) || !isUuid(r.worker_id) || !str(r.created_at) || !KINDS.includes(String(r.kind)) || !STATUSES.includes(String(r.status))) return null;
    return {
      id: r.id, workerId: r.worker_id, workerName: str(r.worker_name) ?? 'Worker', workerPhone: str(r.worker_phone) ?? '', kind: r.kind as Kind, status: r.status as Status,
      subject: str(r.subject) ?? '', body: str(r.body) ?? '', docType: str(r.doc_type), path: str(r.storage_path), oldValue: str(r.old_value), newValue: str(r.new_value),
      reply: str(r.staff_reply), createdAt: r.created_at as string, decidedAt: str(r.decided_at),
    };
  });
}

export type RequestCounts = { open: number; support: number; document: number; changes: number; deactivation: number };

export function parseCounts(json: unknown): RequestCounts {
  const o = obj(json) ?? {};
  return { open: int(o.open), support: int(o.support), document: int(o.document), changes: int(o.changes), deactivation: int(o.deactivation) };
}

export const KIND_LABEL: Record<Kind, string> = { support: 'Message', document: 'New document', name_change: 'Name changed', phone_change: 'Number changed', deactivation: 'Account closure' };

export type ChipTone = 'wait' | 'ok' | 'red' | 'gray';
const STATUS_CHIP: Record<string, { tone: ChipTone; label: string }> = {
  open: { tone: 'wait', label: 'Waiting' },
  done: { tone: 'ok', label: 'Done' },
  approved: { tone: 'ok', label: 'Approved' },
  rejected: { tone: 'red', label: 'Rejected' },
  withdrawn: { tone: 'gray', label: 'Withdrawn' },
};

/** What the card says when the file of a document request is not shown. Only an open request still has a decision to make. */
export function fileMissingText(hasPath: boolean, open: boolean): string {
  if (!hasPath) return 'There is no file with this request.';
  return open ? 'The file could not be loaded. Reload the page before you decide.' : 'The file could not be loaded. It may have been removed since this request was closed.';
}

/**
 * The status chip on a request card. A changed sign-in number or name is already in force when the card appears (the number was proved with a
 * code, the name is saved at once), so "Waiting" would read as if something were pending: it says "Changed" until staff tick it as reviewed, then "Reviewed".
 */
export function statusChip(kind: Kind, status: string): { tone: ChipTone; label: string } {
  const changed = kind === 'phone_change' || kind === 'name_change';
  if (changed && status === 'open') return { tone: 'ok', label: 'Changed' };
  if (changed && status === 'done') return { tone: 'gray', label: 'Reviewed' };
  if (kind === 'deactivation' && status === 'approved') return { tone: 'gray', label: 'Account closed' };
  return STATUS_CHIP[status] ?? { tone: 'gray', label: status };
}

const DOC_LABEL: Record<string, string> = { cnic_front: 'CNIC (front)', cnic_back: 'CNIC (back)', police_cert: 'Police certificate', profile_photo: 'Profile photo' };
export const docLabel = (t: string | null): string => (t ? DOC_LABEL[t] ?? t : 'Document');

/** The identity bucket holds CNIC and the certificate; the profile photo lives in worker-media. */
export const bucketForDoc = (t: string | null): 'identity' | 'worker-media' => (t === 'profile_photo' ? 'worker-media' : 'identity');

/** What staff must know before closing an account at the worker's request (admin_deactivation_check, migration 0090). */
export type ClosureFacts = {
  owed: number; pendingPayments: number; pendingTotal: number;
  activeJobs: number; activeJobList: { code: string; title: string; status: string }[];
  openReports: number; openReportList: { code: string; kind: string; status: string }[];
  blockers: string[]; canApprove: boolean;
};

export function parseClosureFacts(json: unknown): ClosureFacts | null {
  const o = obj(json);
  if (!o || typeof o.can_approve !== 'boolean') return null;
  const list = (v: unknown) => (Array.isArray(v) ? v : []).flatMap((x) => (obj(x) ? [obj(x) as Record<string, unknown>] : []));
  return {
    owed: int(o.owed), pendingPayments: int(o.pending_payments), pendingTotal: int(o.pending_total),
    activeJobs: int(o.active_jobs), activeJobList: list(o.active_job_list).map((j) => ({ code: str(j.code) ?? '', title: str(j.title) ?? '', status: str(j.status) ?? '' })),
    openReports: int(o.open_reports), openReportList: list(o.open_report_list).map((r) => ({ code: str(r.code) ?? '', kind: str(r.kind) ?? '', status: str(r.status) ?? '' })),
    blockers: (Array.isArray(o.blockers) ? o.blockers : []).filter((b): b is string => typeof b === 'string'),
    canApprove: o.can_approve,
  };
}

const BLOCKER_TEXT: Record<string, string> = {
  active_jobs: 'a job is still to do or to be paid for',
  dues_owed: 'the worker still owes DHA money',
  payments_pending: 'a payment from the worker is waiting for confirmation',
};
/** Plain words for what blocks an approval, in the order the database lists them. */
export const blockerText = (blockers: readonly string[]): string[] => blockers.map((b) => BLOCKER_TEXT[b] ?? b);
