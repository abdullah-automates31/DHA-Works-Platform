// Pure rules for the worker and resident verification screens (A03 to A06). No network, no React: unit tested.
// The database enforces the real rules (migration 0038); these only shape what the screens show and prevent
// obviously invalid submissions before they leave the browser.

export type Role = 'worker' | 'resident';
export type Decision = 'approve' | 'ask_for_changes' | 'visit_hq' | 'reject';
export type Tone = 'ok' | 'wait' | 'red';

export const WORKER_TABS = [
  { key: 'pending', label: 'Pending' },
  { key: 'visit_hq', label: 'Visit HQ' },
  { key: 'approved', label: 'Approved' },
  { key: 'rejected', label: 'Rejected' },
] as const;
export const RESIDENT_TABS = [
  { key: 'pending', label: 'Pending' },
  { key: 'needs_changes', label: 'Needs changes' },
  { key: 'approved', label: 'Approved' },
  { key: 'rejected', label: 'Rejected' },
] as const;
export type Tab = 'pending' | 'visit_hq' | 'needs_changes' | 'approved' | 'rejected';

export function tabsFor(role: Role) {
  return role === 'worker' ? WORKER_TABS : RESIDENT_TABS;
}

/**
 * The tab named in the address, or "pending" for anything that is not one of this role's tabs. Workers keep the four
 * tabs above; "needs_changes" (sent back for a new upload, 0113) is reachable by its own link under Pending.
 */
export function parseTab(role: Role, value: unknown): Tab {
  if (role === 'worker' && value === 'needs_changes') return 'needs_changes';
  const found = tabsFor(role).find((t) => t.key === value);
  return found ? found.key : 'pending';
}

/** A whole number from the address bar, or the fallback. Never negative, never NaN. */
export function parsePositiveInt(value: unknown, fallback: number, max = 100000): number {
  if (typeof value !== 'string' || !/^[0-9]{1,6}$/.test(value)) return fallback;
  const n = Number(value);
  return n >= 1 && n <= max ? n : fallback;
}

export const PAGE_SIZE = 25;

/** "12 min" in the first hour, then "20 h", then "3 d"; "just now" under a minute. */
export function waitingText(sinceIso: string, now: Date = new Date()): string {
  const ms = now.getTime() - new Date(sinceIso).getTime();
  if (!Number.isFinite(ms) || ms < 0) return 'just now';
  const minutes = Math.floor(ms / 60_000);
  if (minutes < 1) return 'just now';
  if (minutes < 60) return `${minutes} min`;
  const hours = Math.floor(minutes / 60);
  if (hours < 48) return `${hours} h`;
  return `${Math.floor(hours / 24)} d`;
}

/**
 * The queue's "Waiting" column measures time since the application was last changed (the database's
 * verification_updated_at). That is a waiting time only while the application is open. On Approved and Rejected
 * the same value is the decision date, so the column and the "Sorted by waiting time" note are hidden there.
 */
export function showsWaiting(tab: Tab): boolean {
  return tab !== 'approved' && tab !== 'rejected';
}

export function initials(name: string | null): string {
  // Only words that start with a letter count, so a tag like "[FAKE]" or a bracketed title never becomes the initial.
  const letters = (name ?? '').trim().split(/\s+/).map((w) => w.match(/^\p{L}/u)?.[0]).filter((c): c is string => !!c);
  if (letters.length === 0) return '?';
  return (letters[0]! + (letters.length > 1 ? letters[letters.length - 1]! : '')).toUpperCase();
}

export function phasesText(phases: number[]): string {
  return phases.length === 0 ? 'None' : `Phase ${phases.join(', ')}`;
}

/** Phone as shown to staff: 0321 555 0114 for an 11-digit local number, otherwise as stored. */
export function phoneText(phone: string | null): string {
  if (!phone) return 'No phone';
  const digits = phone.replace(/[^0-9]/g, '');
  return /^0[0-9]{10}$/.test(digits) ? `${digits.slice(0, 4)} ${digits.slice(4, 7)} ${digits.slice(7)}` : phone;
}

// ---------------------------------------------------------------- documents
export type DocType = 'cnic_front' | 'cnic_back' | 'utility_bill' | 'police_cert' | 'profile_photo';

export const DOC_LABEL: Record<DocType, string> = {
  cnic_front: 'CNIC front',
  cnic_back: 'CNIC back',
  utility_bill: 'Utility bill',
  police_cert: 'Police character certificate',
  profile_photo: 'Profile photo',
};

/** ID documents live in the "identity" bucket; the profile photo and voice intro live in "worker-media". */
export function bucketFor(doc: DocType | 'voice'): 'identity' | 'worker-media' {
  return doc === 'profile_photo' || doc === 'voice' ? 'worker-media' : 'identity';
}

export function isDocType(value: unknown): value is DocType {
  return typeof value === 'string' && value in DOC_LABEL;
}

/** The "Documents" cell of the queue. */
export function documentsChip(role: Role, docs: string[], references: number): { label: string; tone: Tone } {
  const has = (d: DocType) => docs.includes(d);
  const missing: string[] = [];
  if (!has('cnic_front') || !has('cnic_back')) missing.push('CNIC');
  if (role === 'resident') {
    if (!has('utility_bill')) missing.push('utility bill');
  } else {
    if (!has('profile_photo')) missing.push('photo');
    if (!has('police_cert') && references < 2) return missing.length === 0 ? { label: 'No certificate, fewer than 2 references', tone: 'red' } : { label: `Missing: ${missing.join(', ')}`, tone: 'red' };
  }
  if (missing.length > 0) return { label: `Missing: ${missing.join(', ')}`, tone: 'red' };
  if (role === 'worker' && !has('police_cert')) return { label: 'References, no certificate', tone: 'wait' };
  return { label: 'All uploaded', tone: 'ok' };
}

// ---------------------------------------------------------------- checklist and decision
export const CHECKLIST: Record<Role, { key: string; label: string }[]> = {
  worker: [
    { key: 'cnic', label: 'CNIC is clear and matches the name' },
    { key: 'photo', label: 'Profile photo shows a clear face' },
    { key: 'police', label: 'Police certificate is valid and readable (or two references given)' },
    { key: 'voice', label: 'Voice introduction is clear' },
  ],
  resident: [
    { key: 'cnic', label: 'CNIC is clear and matches the name' },
    { key: 'bill', label: 'Utility bill is from the last 3 months' },
    { key: 'address', label: 'Address on the bill matches the address given' },
    { key: 'lives', label: 'Resident lives in DHA' },
  ],
};

export const DECISIONS: Record<Role, { key: Decision; label: string; hint: string; cta: string; tone: 'go' | 'stop' }[]> = {
  worker: [
    { key: 'approve', label: 'Approve', hint: 'The worker goes live and can see open jobs.', cta: 'Approve worker', tone: 'go' },
    { key: 'visit_hq', label: 'Send to HQ', hint: 'The worker is asked to come to the DHA office to sort it out in person.', cta: 'Ask worker to visit HQ', tone: 'go' },
    { key: 'ask_for_changes', label: 'Request resubmission', hint: 'The worker is told what to fix or upload again, then sends the application again.', cta: 'Send request to worker', tone: 'go' },
    { key: 'reject', label: 'Reject', hint: 'The application is closed. Give a reason.', cta: 'Reject application', tone: 'stop' },
  ],
  resident: [
    { key: 'approve', label: 'Approve', hint: 'The resident can post jobs and book workers.', cta: 'Approve resident', tone: 'go' },
    { key: 'ask_for_changes', label: 'Ask for changes', hint: 'The resident is told what to fix and can send again.', cta: 'Send request to resident', tone: 'go' },
    { key: 'reject', label: 'Reject', hint: 'The application is closed. Give a reason.', cta: 'Reject application', tone: 'stop' },
  ],
};

export function isDecision(role: Role, value: unknown): value is Decision {
  return DECISIONS[role].some((d) => d.key === value);
}

export type Checks = Record<string, boolean>;

export function emptyChecks(role: Role): Checks {
  return Object.fromEntries(CHECKLIST[role].map((c) => [c.key, false]));
}

export const REASON_MAX = 500;
export const REASON_MIN = 3;

export type Submission = { ok: true } | { ok: false; hint: string };

/** Whether the form may be sent, and if not what to tell the reviewer. Mirrors the database rules. */
export function canSubmit(role: Role, decision: Decision, checks: Checks, reason: string): Submission {
  if (!isDecision(role, decision)) return { ok: false, hint: 'Choose a decision.' };
  if (decision === 'approve') {
    const all = CHECKLIST[role].every((c) => checks[c.key] === true);
    return all ? { ok: true } : { ok: false, hint: 'Tick every checklist item to approve. Or choose another decision.' };
  }
  const r = reason.trim();
  if (r.length < REASON_MIN) return { ok: false, hint: 'Write a reason the applicant will see.' };
  if (r.length > REASON_MAX) return { ok: false, hint: `The reason is too long (${REASON_MAX} characters at most).` };
  return { ok: true };
}

/** The checklist as the database wants it: exactly this role's keys, true or false. Unknown keys are dropped. */
export function normaliseChecks(role: Role, input: unknown): Checks {
  const out = emptyChecks(role);
  if (input && typeof input === 'object') {
    for (const c of CHECKLIST[role]) out[c.key] = (input as Record<string, unknown>)[c.key] === true;
  }
  return out;
}

export function statusChip(status: string): { label: string; tone: Tone | 'blue' } {
  switch (status) {
    case 'pending':
      return { label: 'Pending review', tone: 'wait' };
    case 'visit_hq':
      return { label: 'Asked to visit HQ', tone: 'blue' };
    case 'needs_changes':
      return { label: 'Needs changes', tone: 'wait' };
    case 'approved':
      return { label: 'Approved', tone: 'ok' };
    case 'rejected':
      return { label: 'Rejected', tone: 'red' };
    default:
      return { label: status, tone: 'wait' };
  }
}

// ---------------------------------------------------------------- 0113: document checks, HQ visits, history
export type DocVerdict = 'verified' | 'invalid' | 'needs_resubmission';
export const DOC_VERDICTS: { key: DocVerdict; label: string }[] = [
  { key: 'verified', label: 'Verified' },
  { key: 'invalid', label: 'Invalid' },
  { key: 'needs_resubmission', label: 'Needs a new upload' },
];
export function isDocVerdict(value: unknown): value is DocVerdict {
  return DOC_VERDICTS.some((v) => v.key === value);
}

/** The chip under a document: its current check, or "Not checked", or "New upload" when the file changed after the check. */
export function docCheckChip(check: { verdict: string; stale: boolean } | undefined): { label: string; tone: Tone | 'blue' | 'gray' } {
  if (!check) return { label: 'Not checked', tone: 'gray' };
  if (check.stale) return { label: 'New upload since the check', tone: 'blue' };
  if (check.verdict === 'verified') return { label: 'Verified', tone: 'ok' };
  if (check.verdict === 'invalid') return { label: 'Invalid', tone: 'red' };
  return { label: 'Needs a new upload', tone: 'wait' };
}

export const VISIT_OUTCOMES = [
  { value: 'completed', label: 'Came to HQ' },
  { value: 'missed', label: 'Did not come' },
  { value: 'cancelled', label: 'Visit cancelled' },
] as const;

export function visitStatusText(status: string): string {
  switch (status) {
    case 'scheduled':
      return 'Scheduled';
    case 'completed':
      return 'Came to HQ';
    case 'missed':
      return 'Did not come';
    case 'cancelled':
      return 'Cancelled';
    default:
      return status;
  }
}

/**
 * A "datetime-local" value typed by staff (Karachi wall time, no zone) as an ISO time. Karachi is UTC+5 all year.
 * Returns null for anything that is not a real date and time.
 */
export function karachiInputToIso(value: unknown): string | null {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(value)) return null;
  const ms = Date.parse(`${value}:00+05:00`);
  if (!Number.isFinite(ms)) return null;
  const iso = new Date(ms).toISOString();
  // Reject dates the browser would roll over (31 Feb): converting back must give the same wall time.
  const back = new Date(ms + 5 * 3600_000).toISOString().slice(0, 16);
  return back === value ? iso : null;
}

/** Masks a CNIC-looking search so it never shows in full on screen: 42101-*******-7. Anything else is unchanged. */
export function maskCnicText(text: string): string {
  return text.replace(/\b(\d{5})-?(\d{7})-?(\d)\b/g, '$1-*******-$3');
}

export type TimelineEvent = { at: string; title: string; detail: string | null; by: string | null };

const DECISION_TEXT: Record<string, string> = {
  approve: 'Approved',
  ask_for_changes: 'Asked to fix or upload again',
  visit_hq: 'Sent to HQ',
  reject: 'Rejected',
};

/** One list, newest first, of everything that happened to an application: sent, documents checked, decided, HQ visits. */
export function timeline(d: {
  submissions: string[];
  history: { decision: string; reason: string | null; decidedAt: string; by: string | null }[];
  docCheckLog: { type: DocType; verdict: string; note: string | null; at: string; by: string | null }[];
  hqVisits: { scheduledFor: string | null; status: string; note: string | null; outcomeNote: string | null; createdAt: string; createdBy: string | null; recordedAt: string | null; recordedBy: string | null }[];
}): TimelineEvent[] {
  const out: TimelineEvent[] = [];
  for (const at of d.submissions) out.push({ at, title: 'Application sent for review', detail: null, by: null });
  for (const h of d.history) out.push({ at: h.decidedAt, title: DECISION_TEXT[h.decision] ?? h.decision.replaceAll('_', ' '), detail: h.reason, by: h.by });
  for (const c of d.docCheckLog) {
    const verdict = DOC_VERDICTS.find((v) => v.key === c.verdict)?.label ?? c.verdict;
    out.push({ at: c.at, title: `${DOC_LABEL[c.type]}: ${verdict}`, detail: c.note, by: c.by });
  }
  for (const v of d.hqVisits) {
    if (v.scheduledFor) out.push({ at: v.createdAt, title: 'HQ visit scheduled', detail: v.note, by: v.createdBy });
    if (v.recordedAt) out.push({ at: v.recordedAt, title: `HQ visit: ${visitStatusText(v.status)}`, detail: v.outcomeNote, by: v.recordedBy });
  }
  return out.filter((e) => Number.isFinite(Date.parse(e.at))).sort((a, b) => Date.parse(b.at) - Date.parse(a.at));
}
