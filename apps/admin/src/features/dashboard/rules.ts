// Display rules for the dashboard: labels, bar widths, where an item opens, and the date line. Pure and unit tested.
import { isUuidText, type Activity, type ActivityKind, type Attention, type AttentionKind, type Fees, type Priority, type Stages, type Upcoming } from './parse.ts';

export const STAGE_ROWS: { key: keyof Stages; label: string; tone: 'green' | 'red' | 'gray' }[] = [
  { key: 'open', label: 'Open', tone: 'green' },
  { key: 'scheduled', label: 'Scheduled', tone: 'green' },
  { key: 'in_progress', label: 'In progress', tone: 'green' },
  { key: 'completed', label: 'Completed', tone: 'green' },
  { key: 'cash_collected', label: 'Cash collected', tone: 'green' },
  { key: 'disputed', label: 'Disputed', tone: 'red' },
  { key: 'cancelled', label: 'Cancelled', tone: 'gray' },
  { key: 'expired', label: 'Expired', tone: 'gray' },
];

/** The Jobs list showing exactly the jobs counted in a stage: grouped stages use the stage filter (0063), the rest the status. */
export function stageHref(key: keyof Stages): string {
  if (key === 'open' || key === 'scheduled' || key === 'cash_collected') return `/jobs?stage=${key}`;
  return `/jobs?status=${key}`;
}

/** The "Overdue visits" card opens the Jobs list showing exactly the jobs it counts (0106). It used to be an anchor that only scrolled down the dashboard. */
export const OVERDUE_HREF = '/jobs?stage=overdue';

/** The "Scheduled today" card opens the Jobs list of exactly the visits it counts: status scheduled, agreed start inside today's Karachi day (0127). It used to open every scheduled job. */
export const SCHEDULED_TODAY_HREF = '/jobs?stage=scheduled_today';

export const RANGES = [
  { key: 'today', label: 'Today', title: 'today', jobs: 'Jobs today', activity: 'Today' },
  { key: 'yesterday', label: 'Yesterday', title: 'yesterday', jobs: 'Jobs posted yesterday', activity: 'Yesterday' },
  { key: '7d', label: '7 days', title: 'in the last 7 days', jobs: 'Jobs posted, last 7 days', activity: 'Last 7 days' },
  { key: '30d', label: 'Last 30 days (rolling)', title: 'in the last 30 days', jobs: 'Jobs posted, last 30 days', activity: 'Last 30 days' },
  { key: '90d', label: '90 days', title: 'in the last 90 days', jobs: 'Jobs posted, last 90 days', activity: 'Last 90 days' },
  { key: 'this_month', label: 'This month', title: 'this month', jobs: 'Jobs posted this month', activity: 'This month' },
  { key: 'prev_month', label: 'Last month', title: 'last month', jobs: 'Jobs posted last month', activity: 'Last month' },
] as const;
export type Range = (typeof RANGES)[number]['key'];

export function parseRange(v: unknown): Range {
  return RANGES.find((r) => r.key === v)?.key ?? 'today';
}

export function rangeTitle(r: Range): string {
  return RANGES.find((x) => x.key === r)?.title ?? 'today';
}

// ---- Custom range (migration 0103): two whole Karachi days, both included -------------------------------------------------------
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
export const CUSTOM_MIN = '2020-01-01';
export const CUSTOM_MAX_DAYS = 365;

/** A real calendar date written 2026-12-05 (not 2026-02-30, not 5/12/2026). Returns its day number (days since 1970), or null. */
export function dayNumber(v: unknown): number | null {
  if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return null;
  const [y, m, d] = v.split('-').map(Number) as [number, number, number];
  const t = Date.UTC(y, m - 1, d);
  const back = new Date(t);
  if (back.getUTCFullYear() !== y || back.getUTCMonth() !== m - 1 || back.getUTCDate() !== d) return null;
  return t / 86_400_000;
}

/** "5 Dec 2026". */
export function dayText(v: string): string {
  const [y, m, d] = v.split('-').map(Number) as [number, number, number];
  return `${d} ${MONTHS[m - 1] ?? ''} ${y}`;
}

export type CustomRange =
  | { ok: true; from: string; to: string; rpc: string; title: string; label: string }
  | { ok: false; hint: string };

/** The two dates of the custom form. The database checks again; this only gives a friendly message and builds the period text. */
export function parseCustomRange(from: unknown, to: unknown): CustomRange {
  const f = dayNumber(from);
  const t = dayNumber(to);
  if (f === null || t === null) return { ok: false, hint: 'Choose a start date and an end date.' };
  if (f > t) return { ok: false, hint: 'The start date is after the end date.' };
  if (f < (dayNumber(CUSTOM_MIN) as number)) return { ok: false, hint: `Dates start from ${dayText(CUSTOM_MIN)}.` };
  if (t - f > CUSTOM_MAX_DAYS) return { ok: false, hint: 'Choose at most one year.' };
  const fs = from as string;
  const ts = to as string;
  const label = f === t ? dayText(fs) : `${dayText(fs)} to ${dayText(ts)}`;
  return { ok: true, from: fs, to: ts, rpc: `custom:${fs}:${ts}`, title: f === t ? `on ${dayText(fs)}` : `from ${dayText(fs)} to ${dayText(ts)}`, label };
}

export const PRIORITY_CHIP: Record<Priority, { label: string; tone: 'red' | 'wait' | 'blue' | 'gray' }> = {
  urgent: { label: 'Urgent', tone: 'red' },
  high: { label: 'High', tone: 'wait' },
  normal: { label: 'Normal', tone: 'blue' },
  low: { label: 'Low', tone: 'gray' },
};

/** Only High and Urgent get a chip: when every row says "Normal" the chip tells staff nothing (owner, 13 Dec 2026). */
export function showsPriority(p: Priority): boolean {
  return p === 'urgent' || p === 'high';
}

/** The stuck reasons the database stores (scheduled sweep, migration 0011), in plain words for staff. */
const STUCK_REASON: Record<string, string> = {
  scheduled_not_started: 'Visit time passed, not started',
  in_progress_not_completed: 'Started, not finished',
  cash_not_recorded: 'Finished, cash not recorded',
  'no update': 'No update',
};

/** A stuck reason as staff read it; an unknown code still reads as words, never as snake_case. */
export function stuckReasonText(code: string | null | undefined): string {
  const c = (code ?? '').trim();
  if (!c) return 'No update';
  const known = STUCK_REASON[c];
  if (known) return known;
  const words = c.replace(/_/g, ' ');
  return words.charAt(0).toUpperCase() + words.slice(1);
}

/**
 * Title and detail line of a Needs attention row. A stuck job reads "DW-2061 · wall painting" with the reason in plain words
 * below; the word "stuck" is left to the chip. Every other kind keeps what the database sent.
 */
export function attentionText(a: Pick<Attention, 'kind' | 'title' | 'detail' | 'ref'>): { title: string; detail: string } {
  if (a.kind !== 'stuck') return { title: a.title, detail: a.detail };
  const code = a.ref || a.title.replace(/ looks stuck$/, '');
  const parts = a.detail.split(' · ');
  const reason = parts.length > 1 ? parts.pop() ?? '' : '';
  const jobTitle = parts.join(' · ').trim();
  return { title: jobTitle ? `${code} · ${jobTitle}` : code, detail: stuckReasonText(reason) };
}

/** "1 job posted", "3 jobs posted". */
export function countText(n: number, one: string, many: string): string {
  return `${n} ${n === 1 ? one : many}`;
}

/** The dot beside a DHA fee line: its colour only when there is money in it, grey at Rs 0 (red never means nothing). */
export function feeDot(tone: 'green' | 'red' | 'amber' | 'gray', amount: number): string {
  if (amount <= 0) return '#B7C6D8';
  return { green: '#0B3A73', red: '#C0392B', amber: '#C77700', gray: '#8497AE' }[tone];
}

export const ACTIVITY_CHIP: Record<ActivityKind, { label: string; tone: 'ok' | 'wait' | 'red' | 'blue' | 'pur' | 'gray' }> = {
  registered: { label: 'New user', tone: 'blue' },
  verified: { label: 'Verification', tone: 'ok' },
  job: { label: 'Job', tone: 'gray' },
  cancellation: { label: 'Cancel', tone: 'pur' },
  report: { label: 'Report', tone: 'wait' },
  account: { label: 'Account', tone: 'red' },
};

/** Where an activity item opens. An odd id never builds a link. */
export function activityHref(a: Pick<Activity, 'link' | 'linkId'>): string {
  if (!isUuidText(a.linkId)) return '/dashboard';
  if (a.link === 'worker') return `/workers/${a.linkId}`;
  if (a.link === 'resident') return `/residents/${a.linkId}`;
  if (a.link === 'job') return `/jobs/${a.linkId}`;
  if (a.link === 'report') return `/reports/${a.linkId}`;
  return `/users/${a.linkId}`;
}

/** Bar width in percent, relative to the biggest stage. A non-zero count always shows at least a sliver. */
export function barPercent(count: number, max: number): number {
  if (!(count > 0) || !(max > 0)) return 0;
  return Math.min(100, Math.max(4, Math.round((count / max) * 100)));
}

export function maxStage(stages: Stages): number {
  return Math.max(0, ...Object.values(stages));
}

export const KIND_CHIP: Record<AttentionKind, { label: string; tone: 'red' | 'wait' | 'blue' | 'pur' }> = {
  unsafe: { label: 'Unsafe', tone: 'red' },
  report: { label: 'Report', tone: 'blue' },
  worker: { label: 'Worker', tone: 'wait' },
  resident: { label: 'Resident', tone: 'wait' },
  cancellation: { label: 'Cancel', tone: 'pur' },
  stuck: { label: 'Stuck', tone: 'wait' },
  suspended_active: { label: 'Suspended', tone: 'red' },
  overdue: { label: 'Overdue', tone: 'red' },
};

/** Where an attention item opens: an application its review screen, a report its case, a stuck job its page, a cancellation request the requests list. */
export function attentionHref(a: Pick<Attention, 'id' | 'kind'>): string {
  if (a.kind === 'worker' && isUuidText(a.id)) return `/workers/${a.id}`;
  if (a.kind === 'resident' && isUuidText(a.id)) return `/residents/${a.id}`;
  if ((a.kind === 'unsafe' || a.kind === 'report') && isUuidText(a.id)) return `/reports/${a.id}`;
  if (a.kind === 'unsafe' || a.kind === 'report') return '/reports';
  if ((a.kind === 'stuck' || a.kind === 'suspended_active' || a.kind === 'overdue') && isUuidText(a.id)) return `/jobs/${a.id}`;
  if (a.kind === 'cancellation') return '/jobs/cancellations';
  return '/jobs';
}

/** Where an upcoming visit opens. An odd id never builds a link. */
export function upcomingHref(u: Pick<Upcoming, 'id'>): string {
  return isUuidText(u.id) ? `/jobs/${u.id}` : '/jobs';
}

/** The fee snapshot as rows, in the order the owner reads them. The four parts never overlap (see the Fees type). */
export function feeRows(f: Fees): { key: 'collected' | 'outstanding' | 'awaiting' | 'waived'; label: string; amount: number; note: string; tone: 'green' | 'red' | 'amber' | 'gray' }[] {
  return [
    { key: 'collected', label: 'Collected, all time', amount: f.collected, note: f.collectedToday > 0 || f.collectedMonth > 0 ? `${rs(f.collectedToday)} today · ${rs(f.collectedMonth)} this month` : 'Confirmed by staff', tone: 'green' },
    { key: 'outstanding', label: 'Outstanding', amount: f.outstanding, note: 'Still owed, nothing sent yet', tone: 'red' },
    { key: 'awaiting', label: 'Awaiting confirmation', amount: f.awaiting, note: f.awaitingCount === 1 ? '1 payment to check' : `${f.awaitingCount} payments to check`, tone: 'amber' },
    { key: 'waived', label: 'Waived', amount: f.waived, note: f.waivedCount === 1 ? '1 due waived by staff' : `${f.waivedCount} dues waived by staff`, tone: 'gray' },
  ];
}

/** "Rs 1,250". */
export const rs = (n: number): string => `Rs ${Math.round(n).toLocaleString('en-US')}`;

/** "12 min ago", "3 h ago", "2 d ago". */
export function agoText(sinceIso: string | null, now: Date = new Date()): string {
  if (!sinceIso) return '-';
  const ms = now.getTime() - Date.parse(sinceIso);
  if (!Number.isFinite(ms) || ms < 0) return 'just now';
  const min = Math.floor(ms / 60_000);
  if (min < 1) return 'just now';
  if (min < 60) return `${min} min ago`;
  const h = Math.floor(min / 60);
  if (h < 48) return `${h} h ago`;
  return `${Math.floor(h / 24)} d ago`;
}

/** "Oldest waiting 20 h", or null when nobody waits. */
export function oldestText(count: number, sinceIso: string | null, now: Date = new Date()): string | null {
  if (count === 0 || !sinceIso) return null;
  const ms = now.getTime() - Date.parse(sinceIso);
  if (!Number.isFinite(ms) || ms < 0) return 'Oldest waiting just now';
  const h = Math.floor(ms / 3_600_000);
  if (ms < 60_000) return 'Oldest waiting just now';
  if (h < 1) return `Oldest waiting ${Math.floor(ms / 60_000)} min`;
  return h < 48 ? `Oldest waiting ${h} h` : `Oldest waiting ${Math.floor(h / 24)} d`;
}

/** "Saturday, 24 October" in Karachi time, whatever the server's own time zone is. */
export function dateLine(now: Date = new Date()): string {
  // Built from parts so the punctuation does not depend on the Node/ICU version.
  const parts = new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'Asia/Karachi' }).formatToParts(now);
  const get = (type: string) => parts.find((p) => p.type === type)?.value ?? '';
  return `${get('weekday')}, ${get('day')} ${get('month')}`;
}

/** Every dashboard list (upcoming schedule, needs attention, jobs by stage, recent activity) shows this many rows first; "Show all" opens the rest, "Show less" folds it back. */
export const SHOW_FIRST = 5;

/** How many rows are visible: all of them when expanded, otherwise the first `first`; never more than the total, never negative. */
export function visibleCount(total: number, expanded: boolean, first: number = SHOW_FIRST): number {
  const t = Math.max(0, total);
  return expanded ? t : Math.min(t, Math.max(0, first));
}
