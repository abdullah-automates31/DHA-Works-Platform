// Pure rules for W11 My jobs and W12 Job status (unit tested with node --test). Everything here is derived from
// what the database already returns for the worker (worker_jobs plus the worker's own interest, quote and cash row).
// Times are the phone's local time. All sentences come from src/i18n/en.ts.
import { t } from '../../i18n/index.ts';

export type MyJob = {
  id: string;
  code: string;
  status: string;
  title: string;
  phase: number;
  lane: string;
  scheduledStart: string | null;
  scheduledEnd: string | null;
  startedAt: string | null;
  completedAt: string | null;
  isMine: boolean | null; // true only when this worker's quote was accepted
  myQuoteStatus: string | null;
  myQuoteTotal: number | null;
  residentName: string | null; // filled by the database only for the worker who won the job
  residentPhone: string | null;
  plotNo: string | null;
  floor: string | null;
  cancellationPending: boolean;
  cashRecorded?: boolean; // the worker has already entered the cash amount (since worker-only cash the job is then cash_collected; kept as a guard)
  // Why and when a closed job closed (migration 0099); all empty for a job that is not closed.
  closureKind?: 'cancelled' | 'expired' | 'closed_no_visit' | null;
  closedAt?: string | null;
  closureReason?: string | null; // what DHA staff wrote; only the worker the job was assigned to receives it
  closedByStaff?: boolean;
  closureDetail?: number | null; // hours an open job was live, or the days set for closing a job nobody visited
};

export type JobKind =
  | 'interested'
  | 'quoted'
  | 'scheduled'
  | 'in_progress'
  | 'completed'
  | 'cash_collected'
  | 'reviewed'
  | 'disputed'
  | 'cancelled'
  | 'expired'
  | 'not_chosen';

/** Where the worker stands on a job, from the job status, their quote and whether they won it. */
export function jobKind(job: Pick<MyJob, 'status' | 'isMine' | 'myQuoteStatus'>): JobKind {
  switch (job.status) {
    case 'cancelled':
      return 'cancelled';
    case 'expired':
      return 'expired';
    case 'open':
    case 'interested':
    case 'quoted':
      if (job.myQuoteStatus === 'sent') return 'quoted';
      if (job.myQuoteStatus === 'rejected') return 'not_chosen'; // a rejected worker cannot quote the same job again
      return 'interested';
    default: {
      if (job.isMine !== true) return 'not_chosen'; // somebody else's job now
      if (job.status === 'accepted' || job.status === 'scheduled') return 'scheduled';
      if (job.status === 'in_progress') return 'in_progress';
      if (job.status === 'completed') return 'completed';
      if (job.status === 'cash_collected') return 'cash_collected';
      if (job.status === 'reviewed') return 'reviewed';
      if (job.status === 'disputed') return 'disputed';
      return 'not_chosen';
    }
  }
}

// ---------------------------------------------------------------- tabs
export type MyJobsTab = 'active' | 'completed' | 'all' | 'overdue';

const ACTIVE: JobKind[] = ['interested', 'quoted', 'scheduled', 'in_progress', 'completed', 'disputed'];
const FINISHED: JobKind[] = ['cash_collected', 'reviewed'];

/**
 * Active = anything that still needs the worker or is waiting (a completed job stays here until its cash is
 * recorded, as in the design). Completed = cash recorded or reviewed. All = everything, including jobs that were
 * cancelled, expired or given to another worker.
 */
export function inTab(kind: JobKind, tab: MyJobsTab): boolean {
  if (tab === 'all') return true;
  // Overdue needs the visit time as well as the kind: use inTabJob. By kind alone only a scheduled job can be overdue.
  if (tab === 'overdue') return kind === 'scheduled';
  return (tab === 'active' ? ACTIVE : FINISHED).includes(kind);
}

/** The same as inTab, but for the Overdue tab it also checks the agreed time (the fixed two-hour rule). */
export function inTabJob(job: Pick<MyJob, 'status' | 'isMine' | 'myQuoteStatus' | 'scheduledStart'>, tab: MyJobsTab, now: Date = new Date()): boolean {
  const kind = jobKind(job);
  if (tab === 'overdue') return isOverdue(kind, job.scheduledStart, now);
  return inTab(kind, tab);
}

const ORDER: JobKind[] = ['in_progress', 'scheduled', 'completed', 'disputed', 'quoted', 'interested', 'cash_collected', 'reviewed', 'not_chosen', 'cancelled', 'expired'];

/** Most urgent first; scheduled jobs by visit time; finished jobs newest first. */
export function sortJobs<T extends Pick<MyJob, 'status' | 'isMine' | 'myQuoteStatus' | 'scheduledStart' | 'completedAt'>>(jobs: readonly T[]): T[] {
  return [...jobs].sort((a, b) => {
    const ka = ORDER.indexOf(jobKind(a));
    const kb = ORDER.indexOf(jobKind(b));
    if (ka !== kb) return ka - kb;
    const kind = jobKind(a);
    if (kind === 'scheduled' || kind === 'in_progress') return time(a.scheduledStart) - time(b.scheduledStart);
    return time(b.completedAt ?? b.scheduledStart) - time(a.completedAt ?? a.scheduledStart);
  });
}

function time(iso: string | null | undefined): number {
  const t = iso ? new Date(iso).getTime() : NaN;
  return Number.isNaN(t) ? 0 : t;
}

// ---------------------------------------------------------------- progress bar (9 segments, from the design)
export const SEGMENTS = 9;

/** Interested 3, Scheduled 5, In progress 6, Completed 7 (as drawn in W06 and W11); the rest continue the pattern. */
export function progressSegments(kind: JobKind): number {
  switch (kind) {
    case 'interested':
      return 3;
    case 'quoted':
      return 4;
    case 'scheduled':
      return 5;
    case 'in_progress':
      return 6;
    case 'completed':
      return 7;
    case 'cash_collected':
      return 8;
    case 'reviewed':
      return 9;
    default:
      return 0; // disputed, cancelled, expired, not chosen: no bar
  }
}

// ---------------------------------------------------------------- chips
export type ChipStyle = { label: string; bg: string; fg: string };

// Colours from the approved chip palette (SPEC.md: wait/quoted, scheduled, in progress, done, declined) and .c-open.
const MINT = { bg: '#E9EEF6', fg: '#082B57' };
export function chipFor(kind: JobKind): ChipStyle {
  switch (kind) {
    case 'interested':
      return { label: t('myjobs.chip.interested'), ...MINT };
    case 'quoted':
      return { label: t('myjobs.chip.quoted'), bg: '#F6E7B4', fg: '#5C4300' };
    case 'scheduled':
      return { label: t('myjobs.chip.scheduled'), bg: '#D6DFEB', fg: '#0B3A73' };
    case 'in_progress':
      return { label: t('myjobs.chip.inProgress'), bg: '#C3D2E6', fg: '#082B57' };
    case 'completed':
      return { label: t('myjobs.chip.completed'), bg: '#E3E9F2', fg: '#0E4486' };
    case 'cash_collected':
      return { label: t('myjobs.chip.cashCollected'), bg: '#E3E9F2', fg: '#0E4486' };
    case 'reviewed':
      return { label: t('myjobs.chip.reviewed'), bg: '#E3E9F2', fg: '#0E4486' };
    case 'disputed':
      return { label: t('myjobs.chip.underReview'), bg: '#FADCDA', fg: '#99191A' };
    case 'cancelled':
      return { label: t('myjobs.chip.cancelled'), bg: '#FADCDA', fg: '#99191A' };
    case 'expired':
      return { label: t('myjobs.chip.expired'), bg: '#FADCDA', fg: '#99191A' };
    case 'not_chosen':
      return { label: t('myjobs.chip.rejected'), bg: '#E3EBF3', fg: '#3D4E5B' };
  }
}

// ---------------------------------------------------------------- overdue (migration 0088)
/** A scheduled job counts as Overdue this long after its agreed time (fixed; the customer app uses the same number). */
export const OVERDUE_HOURS = 2;

/**
 * True when a scheduled visit's agreed time passed more than OVERDUE_HOURS ago. Nothing is stored: the worker is asked what happened
 * (Start job, or "I could not come" which is the normal cancellation request) and staff decide, so a job is never closed by a guess.
 */
export function isOverdue(kind: JobKind, start: string | null | undefined, now: Date = new Date()): boolean {
  if (kind !== 'scheduled' || !start) return false;
  const at = new Date(start).getTime();
  return !Number.isNaN(at) && now.getTime() > at + OVERDUE_HOURS * 3_600_000;
}

/** A tab name with a number behind it, only when the number is above 0 ("Overdue 2"); otherwise just the name. */
export function tabLabel(label: string, count: number): string {
  return count > 0 ? t('myjobs.tabWithCount', { label, n: String(count) }) : label;
}

/** The chip shown instead of "Scheduled" while a visit is overdue. */
export function overdueChip(): ChipStyle {
  return { label: t('myjobs.chip.overdue'), bg: '#FADCDA', fg: '#99191A' };
}

/**
 * How long a visit has been overdue, counted from the agreed time: whole hours up to a day ("2 hours", "23 hours"), then whole days
 * ("1 day", "3 days"). Null when the time is missing or not yet overdue. It is worked out from `now`, so it grows while the screen stays open.
 */
export function overdueDuration(start: string | null | undefined, now: Date = new Date()): { unit: 'hour' | 'day'; n: number } | null {
  if (!start) return null;
  const at = new Date(start).getTime();
  if (Number.isNaN(at) || now.getTime() <= at + OVERDUE_HOURS * 3_600_000) return null;
  const hours = Math.floor((now.getTime() - at) / 3_600_000);
  return hours >= 24 ? { unit: 'day', n: Math.floor(hours / 24) } : { unit: 'hour', n: hours };
}

/** "Overdue by 5 hours" or "Overdue by 1 day"; empty when the visit is not overdue. */
export function overdueByText(start: string | null | undefined, now: Date = new Date()): string {
  const d = overdueDuration(start, now);
  if (!d) return '';
  const key = d.unit === 'hour' ? (d.n === 1 ? 'myjobs.overdueByHour' : 'myjobs.overdueByHours') : d.n === 1 ? 'myjobs.overdueByDay' : 'myjobs.overdueByDays';
  return t(key, { n: String(d.n) });
}

// ---------------------------------------------------------------- closed jobs (migration 0099)
export type ClosureView = { title: string; lines: string[] };

/**
 * What the job screen says about a job that is cancelled or expired: what happened, when, and why where the database knows.
 * The staff member is never named. A missing reason or time is handled in words, never left blank or invented.
 */
export function closureView(job: Pick<MyJob, 'closureKind' | 'closedAt' | 'closureReason' | 'closedByStaff' | 'closureDetail'>): ClosureView | null {
  const kind = job.closureKind;
  if (!kind) return null;
  const lines: string[] = [];
  const when = job.closedAt ? stamp(job.closedAt) : '';
  if (when) lines.push(t('myjobs.closure.closedAt', { when }));
  if (kind === 'cancelled') {
    if (job.closedByStaff) lines.push(t('myjobs.closure.byStaff'));
    const reason = (job.closureReason ?? '').trim();
    lines.push(reason ? t('myjobs.closure.reason', { reason }) : t('myjobs.closure.noReason'));
    return { title: t('myjobs.closure.cancelledTitle'), lines };
  }
  const n = typeof job.closureDetail === 'number' && Number.isFinite(job.closureDetail) ? job.closureDetail : null;
  if (kind === 'expired') {
    if (n !== null) lines.push(t('myjobs.closure.expiredBody', { n: String(n) }));
    return { title: t('myjobs.closure.expiredTitle'), lines };
  }
  lines.push(t('myjobs.closure.closedNoVisitBody', { n: String(n ?? 0) }));
  return { title: t('myjobs.closure.closedNoVisitTitle'), lines };
}

/**
 * The generic status note ("This job expired / Nobody was chosen within 24 hours") repeats what the closure card already says, so an expired job that has
 * closure information shows the closure card only. Without closure information (no time and no detail) the generic note stays, so the screen never loses its explanation. Cancelled jobs keep
 * their note: it carries the "do not travel" warning.
 */
export function hidesStatusNote(kind: JobKind, closure: ClosureView | null): boolean {
  return kind === 'expired' && closure !== null && closure.lines.length > 0;
}

// ---------------------------------------------------------------- what the main button does
export type ActionKind = 'create_quote' | 'waiting' | 'change_quote' | 'start' | 'complete' | 'record_cash' | 'back' | 'find_jobs' | 'help';

/** The main action of a job in each state (the bottom button on W12; the call-to-action on a W11 card). */
export function primaryAction(kind: JobKind, cashRecorded = false, canChangeQuote = false): ActionKind {
  switch (kind) {
    case 'interested':
      return 'create_quote';
    case 'quoted':
      // 0044: until the customer decides, the worker may change their quote once (after the customer's call).
      return canChangeQuote ? 'change_quote' : 'waiting';
    case 'scheduled':
      return 'start';
    case 'in_progress':
      return 'complete';
    case 'completed':
      return cashRecorded ? 'waiting' : 'record_cash';
    case 'cash_collected':
    case 'reviewed':
      return 'back';
    case 'disputed':
      return 'help';
    default:
      return 'find_jobs';
  }
}

/** A job can be reported from the moment it starts until 7 days after completion (docs/DECISIONS.md). */
export function canReport(kind: JobKind): boolean {
  return kind === 'in_progress' || kind === 'completed' || kind === 'cash_collected' || kind === 'reviewed' || kind === 'disputed';
}

const REPORT_WINDOW_MS = 7 * 24 * 60 * 60 * 1000;

/** The worker's jobs that can still be reported: reportable status and, once completed, within 7 days of completion. */
export function reportableJobs(jobs: readonly MyJob[], now: Date): MyJob[] {
  return jobs.filter((job) => {
    if (!canReport(jobKind(job))) return false;
    if (!job.completedAt) return true;
    return now.getTime() - new Date(job.completedAt).getTime() <= REPORT_WINDOW_MS;
  });
}

/** A cancellation request can be filed on an accepted job that has not finished (docs/FEATURES.md, W18). */
export function canRequestCancellation(kind: JobKind, pending: boolean): boolean {
  return !pending && (kind === 'scheduled' || kind === 'in_progress');
}

// ---------------------------------------------------------------- dates and times
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

function clock(d: Date): string {
  const h = d.getHours();
  const m = d.getMinutes();
  return `${h % 12 === 0 ? 12 : h % 12}:${String(m).padStart(2, '0')} ${h < 12 ? 'AM' : 'PM'}`;
}

function dayDiff(a: Date, b: Date): number {
  const start = (d: Date) => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
  return Math.round((start(a) - start(b)) / 86_400_000);
}

/** "Sat 24 Oct, 9:40 AM" for the timeline. */
export function stamp(iso: string | null | undefined): string {
  const t = iso ? new Date(iso) : null;
  if (!t || Number.isNaN(t.getTime())) return '';
  return `${WEEKDAYS[t.getDay()]} ${t.getDate()} ${MONTHS[t.getMonth()]}, ${clock(t)}`;
}

/** "10:30 AM". */
export function clockText(iso: string | null | undefined): string {
  const t = iso ? new Date(iso) : null;
  return !t || Number.isNaN(t.getTime()) ? '' : clock(t);
}

/** "today", "tomorrow" or "Sat 24 Oct". */
export function dayWord(iso: string | null | undefined, now: Date = new Date()): string {
  const t = iso ? new Date(iso) : null;
  if (!t || Number.isNaN(t.getTime())) return '';
  const diff = dayDiff(t, now);
  if (diff === 0) return 'today';
  if (diff === 1) return 'tomorrow';
  if (diff === -1) return 'yesterday';
  return `${WEEKDAYS[t.getDay()]} ${t.getDate()} ${MONTHS[t.getMonth()]}`;
}

function startHour(a: Date): string {
  const hour12 = a.getHours() % 12 === 0 ? 12 : a.getHours() % 12;
  const minutes = a.getMinutes();
  return `${minutes === 0 ? hour12 : `${hour12}:${String(minutes).padStart(2, '0')}`} ${a.getHours() < 12 ? 'AM' : 'PM'}`;
}

/**
 * The visiting time: "11 AM" or "2:30 PM". Only the START is shown. Nobody decides how long a job takes (the resident picks the time
 * to visit and the worker's work decides the rest), and the end stored with a visit is a placeholder (start + 1 hour, migration 0059),
 * so it is never shown; the second argument is kept only so existing callers need no change.
 */
export function windowText(start: string | null | undefined, _end?: string | null): string {
  const a = start ? new Date(start) : null;
  if (!a || Number.isNaN(a.getTime())) return '';
  return startHour(a);
}

/** "Today, 11 AM" / "Tomorrow, ..." / "Sat 24 Oct, ..." for a card. */
export function visitLine(start: string | null | undefined, _end?: string | null, now: Date = new Date()): string {
  const day = dayWord(start, now);
  const win = windowText(start);
  if (!day || !win) return '';
  const label = day === 'today' || day === 'tomorrow' || day === 'yesterday' ? day.charAt(0).toUpperCase() + day.slice(1) : day;
  return `${label}, ${win}`;
}

// ---------------------------------------------------------------- the W12 timeline
export type TimelineStep = { label: string; sub: string; state: 'done' | 'current' | 'todo' | 'stop' };

export type TimelineInput = {
  kind: JobKind;
  interestAt: string | null;
  quoteAt: string | null;
  quoteTotal: number | null;
  scheduledStart: string | null;
  scheduledEnd: string | null;
  startedAt: string | null;
  completedAt: string | null;
  cashAmount: number | null;
};

const baseLabels = (): string[] => [
  t('myjobs.chip.interested'),
  t('myjobs.chip.quoted'),
  t('myjobs.chip.scheduled'),
  t('myjobs.chip.inProgress'),
  t('myjobs.chip.completed'),
  t('myjobs.chip.cashCollected'),
  t('myjobs.step.review'),
];
// The step a job is on. A step that has been reached and finished is done (green tick): once the worker completes the job,
// "Completed" is done and "Cash collected" is the one waiting; once the cash is in, "Cash collected" is done too.
const AT: Partial<Record<JobKind, number>> = { interested: 0, quoted: 1, scheduled: 2, in_progress: 3, completed: 5, cash_collected: 6, reviewed: 7 };

function rupees(n: number): string {
  return `Rs ${Math.round(n).toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',')}`;
}

/** The furthest stage the job actually reached, for jobs that stopped (cancelled, expired, not chosen, disputed). */
function reached(i: TimelineInput): number {
  if (i.completedAt) return 4;
  if (i.startedAt) return 3;
  if (i.scheduledStart) return 2;
  if (i.quoteAt) return 1;
  return 0;
}

export function timeline(i: TimelineInput): TimelineStep[] {
  const subs: Record<number, string> = {
    0: stamp(i.interestAt),
    1: i.quoteTotal !== null && i.quoteAt ? t('myjobs.sub.quoteSent', { amount: rupees(i.quoteTotal), time: clockText(i.quoteAt) }) : '',
    2: i.scheduledStart ? `${stamp(i.scheduledStart).split(',')[0]}, ${windowText(i.scheduledStart, i.scheduledEnd)}` : '',
    3: i.startedAt ? t('myjobs.sub.started', { time: clockText(i.startedAt) }) : '',
    4: i.completedAt ? t('myjobs.sub.finished', { time: clockText(i.completedAt) }) : '',
    5: i.cashAmount !== null ? t('myjobs.sub.cashIn', { amount: rupees(i.cashAmount) }) : '',
    6: t('myjobs.sub.rated'),
  };

  const stops: Partial<Record<JobKind, { label: string; sub: string }>> = {
    disputed: { label: t('myjobs.stop.problemLabel'), sub: t('myjobs.stop.problemSub') },
    cancelled: { label: t('myjobs.chip.cancelled'), sub: t('myjobs.stop.cancelledSub') },
    expired: { label: t('myjobs.chip.expired'), sub: t('myjobs.stop.expiredSub') },
    not_chosen: { label: t('myjobs.chip.rejected'), sub: t('myjobs.stop.rejectedSub') },
  };
  const stop = stops[i.kind];
  if (stop) {
    const upTo = i.kind === 'disputed' ? 4 : reached(i);
    const steps: TimelineStep[] = baseLabels().slice(0, upTo + 1).map((label, n) => ({ label, sub: subs[n] ?? '', state: 'done' as const }));
    steps.push({ label: stop.label, sub: stop.sub, state: 'stop' });
    return steps;
  }

  const at = AT[i.kind] ?? 0;
  return baseLabels().map((label, n) => {
    // The customer's rating is not something the worker acts on: until it arrives the Review step is simply still to come.
    const state = n < at ? 'done' : n === at && i.kind !== 'cash_collected' ? 'current' : 'todo';
    // The Review step only says anything once the job is closed; future steps show no detail.
    const sub = state === 'todo' ? '' : n === 6 && i.kind !== 'reviewed' ? '' : (subs[n] ?? '');
    return { label, sub, state } as TimelineStep;
  });
}

// ---------------------------------------------------------------- the W12 note card (headline and body)
export type Note = { headline: string; body: string };

/** Wording follows the design, with the decided corrections: no contact before acceptance, no re-quote after a rejection. */
export function noteFor(job: MyJob, kind: JobKind, now: Date = new Date(), canChangeQuote = false): Note {
  const who = job.residentName ? shortName(job.residentName) : t('myjobs.note.theCustomer');
  switch (kind) {
    case 'interested':
      return { headline: t('myjobs.note.interestedHead'), body: t('myjobs.note.interestedBody') };
    case 'quoted':
      // the worker may change a sent quote once before the customer decides (revise_quote), so the text must not say it cannot be edited
      return { headline: t('myjobs.note.quotedHead'), body: t(canChangeQuote ? 'myjobs.note.quotedBodyChange' : 'myjobs.note.quotedBody') };
    case 'scheduled': {
      const day = dayWord(job.scheduledStart, now);
      const when = day ? t('myjobs.note.visit', { day, window: windowText(job.scheduledStart, job.scheduledEnd) }) : t('myjobs.note.visitTbc');
      const place = [t('myjobs.note.placePhase', { phase: job.phase }), job.lane, job.plotNo ? t('myjobs.note.placeHouse', { plot: job.plotNo }) : '', job.floor ? t('myjobs.note.placeFloor', { floor: job.floor }) : ''].filter(Boolean).join(', ');
      // An overdue visit is in the past: the upcoming-visit wording ("Visit today", "Running late? ... when you arrive") would be wrong
      // and would contradict the red overdue box under it, so the headline and body say it has passed (audit item 1).
      if (day && isOverdue('scheduled', job.scheduledStart, now)) {
        return { headline: t('myjobs.note.visitPast', { day, window: windowText(job.scheduledStart, job.scheduledEnd) }), body: t('myjobs.note.scheduledOverdueBody', { place }) };
      }
      // The customer chose the time; the worker cannot change it. A delay is handled by phone, not in the app.
      const guide = day ? t('myjobs.note.guideFixed') : t('myjobs.note.guideOpen');
      return { headline: when, body: t('myjobs.note.scheduledBody', { place, guide }) };
    }
    case 'in_progress':
      return { headline: t('myjobs.note.inProgressHead'), body: t('myjobs.note.inProgressBody') };
    case 'completed':
      if (job.cashRecorded) return { headline: t('myjobs.note.cashRecordedHead'), body: t('myjobs.note.cashRecordedBody', { who }) };
      return { headline: t('myjobs.note.cashDueHead'), body: t('myjobs.note.cashDueBody', { who }) };
    case 'cash_collected':
      return { headline: t('myjobs.note.ratingHead'), body: t('myjobs.note.ratingBody', { who: capitalize(who) }) };
    case 'reviewed':
      return { headline: t('myjobs.note.reviewedHead'), body: t('myjobs.note.reviewedBody') };
    case 'disputed':
      return { headline: t('myjobs.note.disputedHead'), body: t('myjobs.note.disputedBody') };
    case 'cancelled':
      return { headline: t('myjobs.note.cancelledHead'), body: t('myjobs.note.cancelledBody') };
    case 'expired':
      return { headline: t('myjobs.note.expiredHead'), body: t('myjobs.note.expiredBody') };
    case 'not_chosen':
      return { headline: t('myjobs.note.rejectedHead'), body: t('myjobs.note.rejectedBody') };
  }
}

function capitalize(text: string): string {
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/** "Hira Farooq" -> "Hira F."; only used after the quote was accepted (the database sends no name before). */
export function shortName(fullName: string | null | undefined): string {
  const parts = (fullName ?? '').trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return '';
  if (parts.length === 1) return parts[0] ?? '';
  return `${parts[0]} ${Array.from(parts[parts.length - 1] ?? '')[0]?.toUpperCase() ?? ''}.`;
}

export function initials(fullName: string | null | undefined): string {
  return (fullName ?? '')
    .trim()
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((p) => Array.from(p)[0] ?? '')
    .join('')
    .toUpperCase();
}

/** The customer's number is offered from the moment the quote is accepted and stays on every later stage (16 Nov). */
export function canCall(kind: JobKind): boolean {
  return ['scheduled', 'in_progress', 'completed', 'cash_collected', 'reviewed', 'disputed'].includes(kind);
}

/** A phone number the worker may call: only after acceptance, digits and a leading +. */
export function dialable(phone: string | null | undefined): string | null {
  const clean = (phone ?? '').replace(/[^\d+]/g, '');
  return /^\+?\d{7,15}$/.test(clean) ? clean : null;
}
