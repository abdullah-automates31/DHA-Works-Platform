import type { CronJob, Rule, SystemStatus } from './parse.ts';

// Checks for the settings form. The database repeats them (migration 0042).
export const HELPLINE_PATTERN = /^[0-9+ -]{3,20}$/;
export const EMAIL_PATTERN = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

export type Check = { ok: true } | { ok: false; hint: string };

export function checkSettings(v: { number: string; customerEnabled: boolean; workerEnabled: boolean; reportDays: number; reviewDays: number }): Check {
  const n = v.number.trim();
  if (n !== '' && !HELPLINE_PATTERN.test(n)) return { ok: false, hint: 'The helpline number can only have digits, spaces, + and - (3 to 20 characters).' };
  if ((v.customerEnabled || v.workerEnabled) && n === '') return { ok: false, hint: 'Enter the helpline number before showing it in an app.' };
  if (!Number.isInteger(v.reportDays) || v.reportDays < 1 || v.reportDays > 30) return { ok: false, hint: 'The report window must be 1 to 30 days.' };
  if (!Number.isInteger(v.reviewDays) || v.reviewDays < 1 || v.reviewDays > 30) return { ok: false, hint: 'The review window must be 1 to 30 days.' };
  return { ok: true };
}

export function checkInviteEmail(email: string): Check {
  const e = email.trim().toLowerCase();
  if (e.length > 254 || !EMAIL_PATTERN.test(e)) return { ok: false, hint: 'Enter a valid email address.' };
  return { ok: true };
}

/**
 * The page a new staff member opens to create their password. The token is shown once to the inviter. It sits after
 * the "#" on purpose: a browser never sends that part to the server, so it cannot end up in hosting or proxy logs.
 */
export function inviteLink(origin: string, email: string, token: string): string {
  return `${origin}/accept-invite?${new URLSearchParams({ email }).toString()}#${new URLSearchParams({ token }).toString()}`;
}

const TOKEN_PATTERN = /^[0-9a-f]{20,100}$/i;

/** The invitation token from a URL fragment ("#token=..."), or null when it is missing or not a plain hex token. */
export function tokenFromHash(hash: string | null | undefined): string | null {
  if (typeof hash !== 'string' || hash.length > 300) return null;
  const value = new URLSearchParams(hash.replace(/^#/, '')).get('token');
  return value !== null && TOKEN_PATTERN.test(value) ? value : null;
}

export const PASSWORD_MIN = 12;

export function checkNewPassword(password: string, confirm: string): Check {
  if (password.length < PASSWORD_MIN) return { ok: false, hint: `Use at least ${PASSWORD_MIN} characters.` };
  if (password.length > 72) return { ok: false, hint: 'Use 72 characters at most.' };
  if (password !== confirm) return { ok: false, hint: 'The two passwords are not the same.' };
  return { ok: true };
}

// ---- Rules (migration 0064). The database repeats every check; these give the answer before the page is sent. ----

/** Short unit and a plain-words hint under each editable rule. */
export const RULE_HELP: Record<string, { unit: string; hint: string }> = {
  job_expiry_hours: { unit: 'hours', hint: 'An open job nobody has been booked on expires after this long. Also applies to jobs that are open now.' },
  job_expiry_reminder_hours: { unit: 'hours', hint: 'The resident gets a reminder this long after posting. It must come before the job expires.' },
  max_job_photos: { unit: 'photos', hint: 'The most photos a resident can attach to one job.' },
  stuck_scheduled_hours: { unit: 'hours', hint: 'A booked job that has not started this long after its visiting time is flagged for staff.' },
  stuck_in_progress_hours: { unit: 'hours', hint: 'A job in progress that is not finished this long after it started is flagged for staff.' },
  stuck_cash_hours: { unit: 'hours', hint: 'A finished job without both cash entries after this long is flagged for staff.' },
  top_rated_min_jobs: { unit: 'jobs', hint: 'A worker needs at least this many completed jobs to be shown as Top rated.' },
  top_rated_min_rating: { unit: 'stars', hint: 'And an average rating of at least this (one decimal, for example 4.5).' },
  time_request_max_rounds: { unit: 'times', hint: 'How many times a customer can ask the worker for another arrival time on one quote. 0 switches asking off: the customer can then only accept the time the worker proposed.' },
  busy_estimate_window_hours: { unit: 'hours', hint: 'A worker who is busy with another job must say how long it will take when the visit is within this many hours.' },
  visit_auto_close_days: { unit: 'days', hint: 'A scheduled job whose agreed time passed this many days ago and that nobody started is closed as expired (no visit). 0 means never. Skipped while a cancellation request or an open report exists; both people and staff are told.' },
  dha_fee_percent: { unit: '% of labour', hint: 'DHA’s share of the worker’s LABOUR price (not materials), taken out of the quote: the customer pays the quote only. 0 switches the fee off.' },
  dha_fee_min: { unit: 'Rs', hint: 'The smallest fee on a job that has a labour price (never more than the labour price). 0 means no minimum.' },
  dues_due_days: { unit: 'days', hint: 'How long a worker has to pay each due after they record the cash. Staff suspend by hand when it runs out.' },
  cash_missing_fee_days: { unit: 'days', hint: 'A worker who does not record the cash is charged the DHA fee this long after the job was completed, and is told so. Not while a report or a cancellation request waits. 0 means never.' },
};

export type RuleValues = Record<string, string>;

/** The first problem with the typed values, or null when all of them are fine. Mirrors admin_rules_save. */
export function checkRules(group: 'jobs' | 'workers' | 'dues', rules: Rule[], values: RuleValues): string | null {
  for (const r of rules) {
    const raw = (values[r.key] ?? '').trim();
    if (raw === '' || !/^[0-9]+(\.[0-9]+)?$/.test(raw)) return `${r.label}: enter a number.`;
    const n = Number(raw);
    if (n < r.min || n > r.max) return `${r.label} must be between ${r.min} and ${r.max}.`;
    if (r.integer && !Number.isInteger(n)) return `${r.label} must be a whole number.`;
    if (!r.integer && Math.round(n * 10) / 10 !== n) return `${r.label} can have one decimal at most.`;
  }
  if (group === 'jobs' && values.job_expiry_reminder_hours !== undefined && values.job_expiry_hours !== undefined) {
    if (Number(values.job_expiry_reminder_hours) >= Number(values.job_expiry_hours)) return 'The reminder must come before the job expires.';
  }
  return null;
}

/** True when any typed value differs from what is saved (an empty box counts as a change, so it is not lost silently). */
export function rulesDirty(rules: Rule[], values: RuleValues): boolean {
  return rules.some((r) => {
    const raw = (values[r.key] ?? '').trim();
    return raw === '' || Number(raw) !== r.value;
  });
}

// ---- The settings sections: one place for the navigation, the search and the page titles ----
export type SectionKey = 'helpline' | 'categories' | 'areas' | 'jobs' | 'workers' | 'dues' | 'admins' | 'security' | 'audit' | 'system' | 'errors' | 'danger';
export const SECTION_GROUPS: { title: string; items: { key: SectionKey; label: string; keywords: string }[] }[] = [
  {
    title: 'Platform',
    items: [
      { key: 'helpline', label: 'Helpline and windows', keywords: 'helpline number phone report window review window days' },
      { key: 'categories', label: 'Service categories', keywords: 'category plumbing electrician services workers' },
      { key: 'areas', label: 'Areas', keywords: 'phase dha area location' },
    ],
  },
  {
    title: 'Rules',
    items: [
      { key: 'jobs', label: 'Jobs and booking', keywords: 'job expiry expire reminder photos stuck cash material bill cancellation quote' },
      { key: 'workers', label: 'Workers', keywords: 'top rated rating completed jobs documents cnic police certificate photo verification suspension' },
      { key: 'dues', label: 'DHA fee and dues', keywords: 'fee commission percent dues pay jazzcash easypaisa bank account title minimum days overdue suspend' },
    ],
  },
  {
    title: 'People and security',
    items: [
      { key: 'admins', label: 'Admin accounts', keywords: 'admin staff invite remove last sign in sessions login' },
      { key: 'security', label: 'Security', keywords: 'security two factor code password turnstile bot session timeout login attempts step up' },
    ],
  },
  {
    title: 'Records and system',
    items: [
      { key: 'audit', label: 'Audit log', keywords: 'audit log history activity changes who when filter' },
      { key: 'system', label: 'System status', keywords: 'system status database storage push edge functions backup health scheduled jobs' },
      { key: 'errors', label: 'Crash reports', keywords: 'crash reports app bugs stack version worker customer' },
    ],
  },
];
export const DANGER_ITEM = { key: 'danger' as const, label: 'Danger zone', keywords: 'danger sign out logout force sessions emergency' };
export const SECTION_KEYS: SectionKey[] = [...SECTION_GROUPS.flatMap((g) => g.items.map((i) => i.key)), 'danger'];

/** Settings opens on "Helpline and windows" (the first item of the menu) when no section is chosen or the address is odd (owner, 6 Dec 2026). */
export const DEFAULT_SECTION: SectionKey = 'helpline';

export function parseSection(v: unknown): SectionKey {
  return SECTION_KEYS.find((k) => k === v) ?? DEFAULT_SECTION;
}

/** Sections that match what was typed in the search box (every word must appear in the label or the keywords). */
export function matchSections(query: string): Set<SectionKey> {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  const all = [...SECTION_GROUPS.flatMap((g) => g.items), DANGER_ITEM];
  return new Set(all.filter((i) => words.every((w) => `${i.label} ${i.keywords}`.toLowerCase().includes(w))).map((i) => i.key));
}

// ---- Audit log wording ----
const ACTION_LABEL: Record<string, string> = {
  rules_saved: 'Rules saved',
  settings_saved: 'Helpline and windows saved',
  admins_signed_out: 'Other admin sessions ended',
  staff_invited: 'Admin invited',
  staff_invite_revoked: 'Invite cancelled',
  staff_invite_accepted: 'Invite accepted',
  staff_removed: 'Admin removed',
  staff_note_added: 'Staff note added',
  account_suspended: 'Account suspended',
  account_reactivated: 'Account reactivated',
  dues_overdue_3_days: 'Dues 3 days overdue: worker warned',
  dues_overdue_5_days: 'Dues 5 days overdue: staff decide',
  report_resolved: 'Report resolved',
  report_in_review: 'Report put in review',
  report_call_logged: 'Report call logged',
  verification_decided: 'Verification decided',
  verification_viewed: 'Documents viewed',
  user_viewed: 'Person viewed',
  report_viewed: 'Report viewed',
  verification_reopened: 'Applicant reopened',
  cancelled_by_staff: 'Job cancelled by staff',
  admin_reset_requested: 'Password reset code requested',
  admin_password_reset: 'Password reset',
  admin_reset_code_wrong: 'Wrong password reset code',
  admin_reset_locked: 'Password reset locked',
};

export function actionLabel(action: string): string {
  if (ACTION_LABEL[action]) return ACTION_LABEL[action];
  const text = action.replace(/_/g, ' ').trim();
  return text ? text.charAt(0).toUpperCase() + text.slice(1) : 'Unknown';
}

const keyLabel = (k: string) => k.replace(/_/g, ' ');
const show = (v: unknown): string => (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean' ? String(v) : '-');

/** "job expiry hours: 24 to 48" for a saved change; the reason otherwise. Never prints a whole record. */
export function changeText(a: { action: string; old: Record<string, unknown> | null; new: Record<string, unknown> | null; reason: string | null }): string {
  if ((a.action === 'rules_saved' || a.action === 'settings_saved') && a.new) {
    const parts = Object.keys(a.new).slice(0, 8).map((k) => `${keyLabel(k)}: ${a.old && k in a.old ? show(a.old[k]) : '-'} to ${show(a.new?.[k])}`);
    if (parts.length > 0) return parts.join(', ');
  }
  if (a.action === 'admins_signed_out' && a.new && typeof a.new.sessions_ended === 'number') {
    return `${a.new.sessions_ended} session${a.new.sessions_ended === 1 ? '' : 's'} ended`;
  }
  return a.reason ?? '';
}

export function formatBytes(n: number): string {
  if (!Number.isFinite(n) || n <= 0) return '0 MB';
  if (n < 1024 * 1024) return `${Math.max(0.1, Math.round((n / 1024) * 10) / 10)} KB`;
  if (n < 1024 * 1024 * 1024) return `${Math.round((n / 1024 / 1024) * 10) / 10} MB`;
  return `${Math.round((n / 1024 / 1024 / 1024) * 100) / 100} GB`;
}

// ---- Crash reports and health signals (migrations 0126 and 0136) ----
export const ERROR_DAYS = [1, 7, 30, 90] as const;
export type ErrorDays = (typeof ERROR_DAYS)[number];
export const parseErrorDays = (v: unknown): ErrorDays => ERROR_DAYS.find((d) => String(d) === v) ?? 7;
export const parseErrorApp = (v: unknown): 'worker' | 'customer' | null => (v === 'worker' || v === 'customer' ? v : null);
export const daysLabel = (d: ErrorDays): string => (d === 1 ? 'Last 24 hours' : `Last ${d} days`);

type Signal = { tone: 'ok' | 'wait' | 'red' | 'gray'; state: string };

/** What the app was doing: the error screen was shown, an error behind the screen, or the app closed. */
export function errorKind(kind: string): Signal {
  if (kind === 'fatal') return { tone: 'red', state: 'App closed' };
  if (kind === 'render') return { tone: 'red', state: 'Error screen' };
  if (kind === 'js') return { tone: 'wait', state: 'Background error' };
  return { tone: 'gray', state: kind || 'Unknown' };
}

/** One word for a scheduled job, worst news first. */
export function cronSignal(c: CronJob): Signal {
  if (c.active === false) return { tone: 'red', state: 'Switched off' };
  if (c.status === 'failed') return { tone: 'red', state: 'Failed' };
  if (c.late) return { tone: 'red', state: 'Late' };
  if (c.failed24h) return { tone: 'wait', state: `${c.failed24h} failed in 24 h` };
  if (c.status === null) return { tone: 'gray', state: 'No run yet' };
  if (c.status === 'succeeded') return { tone: 'ok', state: 'Succeeded' };
  return { tone: 'gray', state: c.status.charAt(0).toUpperCase() + c.status.slice(1) };
}

/** Pushes: "given up" ones are never sent (the retry stops after an hour), so they are red however few they are. */
export function pushSignal(p: SystemStatus['push']): Signal {
  if (p.waiting === null || p.givenUp24h === null) {
    const w = p.waiting24h;
    return { tone: w === 0 ? 'ok' : w < 50 ? 'wait' : 'red', state: w === 0 ? 'Nothing waiting' : `${w} waiting` };
  }
  if (p.givenUp24h > 0) return { tone: 'red', state: `${p.givenUp24h} not sent` };
  if (p.waiting > 0) return { tone: p.waiting < 50 ? 'wait' : 'red', state: `${p.waiting} waiting` };
  return { tone: 'ok', state: 'Nothing waiting' };
}

export const SIGN_OUT_WORDS = 'SIGN OUT';

// Deleting a category (owner, 17 Dec): a confirmation dialog first, and the "deleted" message survives the row disappearing.
/** The name echoed back in the "deleted" banner: plain text, at most 40 characters (the category name limit), or null. */
export function deletedCategoryName(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const name = value.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 40);
  return name.length >= 1 ? name : null;
}

/** Where the portal goes after a category is deleted: the categories list with a message (the row itself is gone). */
export function categoryDeletedPath(name: string): string {
  return `/settings?${new URLSearchParams({ tab: 'categories', deleted: name })}`;
}

export const DELETE_CATEGORY_HELP = 'This cannot be undone. Nothing uses this category, so no job or worker is affected.';

// ---- Confirmed removals (owner, 19 Dec 2026): Remove pay account, Cancel invitation, Remove staff ask first, then land back on the list with one of these messages.
// The message comes from this fixed list by key: nothing typed in the address bar is ever shown (the key is looked up, never printed).
export const CONFIRMED_NOTICES = {
  pay_account_removed: { tab: 'dues', text: 'The payment account is removed. Workers no longer see it in My Dues. Payments already made are not changed.' },
  invite_cancelled: { tab: 'admins', text: 'The invitation is cancelled. Its link no longer works.' },
  staff_removed: { tab: 'admins', text: 'The admin is removed and signed out everywhere. They can no longer use the portal. What they did earlier stays in the audit log, together with your reason.' },
} as const;
export type ConfirmedKey = keyof typeof CONFIRMED_NOTICES;

/** The message for ?done=<key> on a settings tab, or null when the key is unknown or belongs to another tab. */
export function confirmedNotice(done: unknown, tab: string): string | null {
  if (typeof done !== 'string' || !Object.hasOwn(CONFIRMED_NOTICES, done)) return null;
  const n = CONFIRMED_NOTICES[done as ConfirmedKey];
  return n.tab === tab ? n.text : null;
}

export function confirmedPath(key: ConfirmedKey): string {
  return `/settings?${new URLSearchParams({ tab: CONFIRMED_NOTICES[key].tab, done: key })}`;
}

export const REMOVE_PAY_ACCOUNT_HELP = 'Workers will no longer see this account in My Dues. Payments already made are not changed. You can add the account again later.';
export const CANCEL_INVITE_HELP = 'The invitation link stops working. The person is not told. You can invite the same email address again later.';
export const REMOVE_STAFF_HELP = 'They are signed out everywhere at once and can no longer use the portal. What they did earlier stays in the audit log, and so does your reason.';
export const REMOVE_STAFF_REASON = { name: 'reason', label: 'Reason (kept in the audit log)', placeholder: 'Why is this admin being removed?', minLength: 3, maxLength: 500 } as const;

/** The category as the page showed it; the database refuses the save when it is no longer the same (0148). */
export function shownCategory(c: { name: string; subtitle: string | null; active: boolean }): string {
  return JSON.stringify({ name: c.name, subtitle: c.subtitle ?? '', active: c.active });
}

/** The saved values a settings form was showing (its hidden "expected" field), sent along so the database can refuse a stale save. */
export function parseExpected(raw: string): Record<string, string | number | boolean> | null {
  try {
    const v: unknown = JSON.parse(raw);
    if (typeof v !== 'object' || v === null || Array.isArray(v)) return null;
    const values = Object.values(v);
    const plain = (x: unknown) => typeof x === 'string' || typeof x === 'boolean' || typeof x === 'number';
    return values.length > 0 && values.length <= 12 && values.every(plain) ? (v as Record<string, string | number | boolean>) : null;
  } catch {
    return null;
  }
}
