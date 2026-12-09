// Pure rules for W15 Notifications (unit tested): what each notification type says, which group it sits in, and
// where it opens. The database writes only the type, the job and a small payload (the job title, sometimes a
// visit time); it never puts a resident's name, phone or address in a notification, so none is shown here.
import { t } from '../../i18n/index.ts';
import { timeAgo } from '../feed/format.ts';
import { dateText } from '../myreports/rules.ts';
import { formatRupees } from '../home/format.ts';
import { dayWord, windowText } from '../myjobs/rules.ts';

export type Notice = {
  id: string;
  type: string;
  jobId: string | null;
  payload: Record<string, unknown> | null;
  readAt: string | null;
  createdAt: string;
};

export type NoticeIcon = 'check' | 'info' | 'alert' | 'job';
export type NoticeView = { title: string; body: string; icon: NoticeIcon; opensJob: boolean; opensReports?: boolean; opensDues?: boolean };

const amountOf = (value: unknown): number => (typeof value === 'number' && Number.isFinite(value) ? value : 0);

function text(value: unknown): string {
  return typeof value === 'string' ? value.trim() : '';
}

/** "Bathroom flush tank leak" or, when the payload has no title, a neutral "your job". */
function jobName(n: Notice): string {
  return text(n.payload?.title) || t('notices.yourJob');
}

/** "DW-2807 (Fix the tap)" when the notice carries the job code (expiry and overdue notices, 0098), otherwise the plain name. */
function jobRef(n: Notice): string {
  const code = text(n.payload?.code);
  return code ? `${code} (${jobName(n)})` : jobName(n);
}

export function describe(n: Notice, now: Date = new Date()): NoticeView {
  const job = jobName(n);
  switch (n.type) {
    case 'new_job': {
      // A job the worker has not accepted yet: it opens the job detail with "Accept this job" (see opensDetail).
      const phase = typeof n.payload?.phase === 'number' ? String(n.payload.phase) : '';
      return {
        title: t('notices.newJobTitle'),
        body: phase ? t('notices.newJobBody', { phase, job }) : t('notices.newJobBody', { phase: '-', job }),
        icon: 'job',
        opensJob: n.jobId !== null,
      };
    }
    case 'quote_accepted': {
      const start = text(n.payload?.start);
      const when = start ? t('notices.quoteAcceptedWhen', { day: dayWord(start, now), window: windowText(start, null) }) : '';
      return { title: t('notices.quoteAcceptedTitle'), body: t('notices.quoteAcceptedBody', { job, when }), icon: 'check', opensJob: true };
    }
    case 'job_reminder': {
      const start = text(n.payload?.start);
      return { title: t('notices.jobReminderTitle'), body: start ? t('notices.jobReminderBody', { job: capitalize(job), window: windowText(start, null) }) : t('notices.jobReminderBodyNoTime', { job: capitalize(job) }), icon: 'alert', opensJob: true };
    }
    case 'busy_eta_needed':
      // The worker took a job while another is in progress and now says how long that one will take (0057): opens the job, where the popup is.
      return { title: t('notices.busyEtaNeededTitle'), body: t('notices.busyEtaNeededBody', { job }), icon: 'alert', opensJob: true };
    case 'time_change_requested':
      // The customer asked for another arrival time (0085): the job screen has the card where the worker answers.
      return { title: t('notices.timeChangeRequestedTitle'), body: t('notices.timeChangeRequestedBody', { job }), icon: 'alert', opensJob: true };
    case 'job_closed_no_visit':
      // A scheduled job nobody visited was closed after the days set in Settings (0088); there is no job screen left to open.
      return { title: t('notices.jobClosedNoVisitTitle'), body: t('notices.jobClosedNoVisitBody', { job: capitalize(job) }), icon: 'alert', opensJob: false };
    case 'busy_eta_expired':
      return { title: t('notices.busyEtaExpiredTitle'), body: t('notices.busyEtaExpiredBody', { job: capitalize(job) }), icon: 'info', opensJob: false };
    case 'quote_not_selected':
      return { title: t('notices.quoteRejectedTitle'), body: t('notices.quoteNotSelectedBody', { job }), icon: 'info', opensJob: false };
    case 'quote_rejected':
      return { title: t('notices.removedTitle'), body: t('notices.removedBody'), icon: 'alert', opensJob: false };
    case 'job_cancelled':
      // The assigned worker can open a cancelled job again (0099): the job screen says why it closed.
      return { title: t('notices.jobCancelledTitle'), body: t('notices.jobCancelledBody'), icon: 'alert', opensJob: n.jobId !== null };
    case 'job_expired':
      return { title: t('notices.jobExpiredTitle'), body: t('notices.jobExpiredBody', { job: capitalize(jobRef(n)) }), icon: 'info', opensJob: true };
    case 'job_expiring':
      // The worker side of the 20-hour reminder (0098): the job is still open, so it opens the job screen.
      return { title: t('notices.jobExpiringTitle'), body: t('notices.jobExpiringBody', { job: capitalize(jobRef(n)) }), icon: 'alert', opensJob: true };
    case 'job_overdue': {
      // A scheduled visit became overdue (0098): the job screen has the Start job and I could not come buttons.
      const start = text(n.payload?.start);
      const when = start ? `${dayWord(start, now)}, ${windowText(start, null)}` : t('notices.earlierTime');
      return { title: t('notices.jobOverdueTitle'), body: t('notices.jobOverdueBody', { job: capitalize(jobRef(n)), when }), icon: 'alert', opensJob: true };
    }
    case 'report_about_review':
      return { title: t('notices.reportAboutReviewTitle'), body: t('notices.reportAboutReviewBody'), icon: 'info', opensJob: false, opensReports: true };
    case 'report_about_closed':
      return { title: t('notices.reportAboutClosedTitle'), body: t('notices.reportAboutClosedBody'), icon: 'info', opensJob: false, opensReports: true };
    case 'cash_collected':
      return { title: t('notices.cashCollectedTitle'), body: t('notices.cashCollectedBody', { job }), icon: 'check', opensJob: true };
    case 'cash_disputed':
      return { title: t('notices.cashUpdateTitle'), body: t('notices.cashUpdateBody', { job }), icon: 'info', opensJob: true };
    case 'job_stuck':
      return { title: t('notices.jobStuckTitle'), body: t('notices.jobStuckBody', { job: capitalize(job) }), icon: 'alert', opensJob: true };
    case 'cancellation_requested':
      return { title: t('notices.cancelRequestedTitle'), body: t('notices.cancelRequestedBody', { job }), icon: 'alert', opensJob: true };
    case 'verification_decided': {
      const d = text(n.payload?.decision);
      // What staff wrote for the applicant (migration 0053); older notices have none and keep the general sentence.
      const reason = text(n.payload?.reason);
      if (d === 'approve') return { title: t('notices.verifyApprovedTitle'), body: t('notices.verifyApprovedBody'), icon: 'check', opensJob: false };
      if (d === 'ask_for_changes') return { title: t('notices.verifyChangesTitle'), body: reason ? t('notices.verifyChangesReasonBody', { reason }) : t('notices.verifyChangesBody'), icon: 'alert', opensJob: false };
      if (d === 'visit_hq') return { title: t('notices.verifyHqTitle'), body: reason ? t('notices.verifyHqReasonBody', { reason }) : t('notices.verifyHqBody'), icon: 'alert', opensJob: false };
      return { title: t('notices.verifyRejectedTitle'), body: reason ? t('notices.verifyRejectedReasonBody', { reason }) : t('notices.verifyRejectedBody'), icon: 'alert', opensJob: false };
    }
    case 'hq_visit_scheduled': {
      // The DHA office visit staff booked or moved (0115): only the time is sent, never the staff note.
      const start = text(n.payload?.start);
      const title = n.payload?.moved === true ? t('notices.hqVisitMovedTitle') : t('notices.hqVisitTitle');
      return { title, body: start ? t('notices.hqVisitBody', { when: `${dayWord(start, now)}, ${windowText(start, null)}` }) : t('notices.hqVisitBodyNoTime'), icon: 'alert', opensJob: false };
    }
    case 'account_reactivated':
      return { title: t('notices.accountReactivatedTitle'), body: n.payload?.expired === true ? t('notices.accountExpiredBody') : t('notices.accountReactivatedBody'), icon: 'check', opensJob: false };
    case 'account_suspended': {
      const reason = text(n.payload?.message);
      const until = dateText(text(n.payload?.until));
      const body = !reason
        ? t('notices.accountSuspendedNoReasonBody')
        : until
          ? t('notices.accountSuspendedUntilBody', { reason, date: until })
          : t('notices.accountSuspendedOpenBody', { reason });
      return { title: t('notices.accountSuspendedTitle'), body, icon: 'alert', opensJob: false };
    }
    case 'report_received':
      return { title: t('notices.reportReceivedTitle'), body: t('notices.reportReceivedBody'), icon: 'info', opensJob: false, opensReports: true };
    case 'report_in_review':
      return { title: t('notices.reportReviewTitle'), body: t('notices.reportReviewBody'), icon: 'info', opensJob: false, opensReports: true };
    case 'report_resolved':
      return {
        title: t('notices.reportResolvedTitle'),
        body: n.payload?.outcome === 'action_taken' ? t('notices.reportResolvedActionBody') : t('notices.reportResolvedNoActionBody'),
        icon: 'check',
        opensJob: false,
        opensReports: true,
      };
    case 'report_warning':
      return { title: t('notices.reportWarningTitle'), body: t('notices.reportWarningBody', { message: text(n.payload?.message) || t('notices.updateGeneric') }), icon: 'alert', opensJob: false };
    case 'staff_message':
      return { title: t('notices.staffMessageTitle'), body: t('notices.staffMessageBody', { message: text(n.payload?.text) || t('notices.updateGeneric') }), icon: 'info', opensJob: false };
    case 'dues_reminder': {
      const overdue = amountOf(n.payload?.overdue);
      return {
        title: t('notices.duesReminderTitle'),
        body: overdue > 0 ? t('notices.duesReminderOverdueBody', { overdue: formatRupees(overdue) }) : t('notices.duesReminderBody', { owed: formatRupees(amountOf(n.payload?.owed)) }),
        icon: 'alert',
        opensJob: false,
        opensDues: true,
      };
    }
    case 'dues_payment_decided': {
      const amount = formatRupees(amountOf(n.payload?.amount));
      const reason = text(n.payload?.reason);
      if (n.payload?.status === 'rejected') {
        return { title: t('notices.duesRejectedTitle'), body: reason ? t('notices.duesRejectedReasonBody', { amount, reason }) : t('notices.duesRejectedBody', { amount }), icon: 'alert', opensJob: false, opensDues: true };
      }
      return { title: t('notices.duesConfirmedTitle'), body: t('notices.duesConfirmedBody', { amount }), icon: 'check', opensJob: false, opensDues: true };
    }
    case 'dues_warning':
      return { title: t('notices.duesWarningTitle'), body: t('notices.duesWarningBody', { message: text(n.payload?.message) || t('notices.updateGeneric') }), icon: 'alert', opensJob: false, opensDues: true };
    case 'cancellation_declined':
      return { title: t('notices.cancelDeclinedTitle'), body: t('notices.cancelDeclinedBody', { job, message: text(n.payload?.message) }).trim(), icon: 'alert', opensJob: true };
    case 'new_sign_in':
      return { title: t('notices.newSignInTitle'), body: t('notices.newSignInBody'), icon: 'alert', opensJob: false };
    default:
      return { title: t('notices.updateTitle'), body: n.jobId ? t('notices.updateBody', { job }) : t('notices.updateGeneric'), icon: 'job', opensJob: n.jobId !== null };
  }
}

/** A new job is not the worker's yet, so it opens the job detail (with "Accept this job"), not the status screen. */
export function opensDetail(n: Notice): boolean {
  return n.type === 'new_job';
}

function capitalize(value: string): string {
  return value.charAt(0).toUpperCase() + value.slice(1);
}

// ---------------------------------------------------------------- grouping
export type Group = { key: 'today' | 'earlier'; items: Notice[] };

function sameDay(iso: string, now: Date): boolean {
  const d = new Date(iso);
  return d.getFullYear() === now.getFullYear() && d.getMonth() === now.getMonth() && d.getDate() === now.getDate();
}

/** Newest first, split into Today and Earlier (empty groups are left out). */
export function groupNotices(list: readonly Notice[], now: Date = new Date()): Group[] {
  const sorted = [...list].sort((a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime());
  const today = sorted.filter((n) => sameDay(n.createdAt, now));
  const earlier = sorted.filter((n) => !sameDay(n.createdAt, now));
  return [
    ...(today.length > 0 ? [{ key: 'today' as const, items: today }] : []),
    ...(earlier.length > 0 ? [{ key: 'earlier' as const, items: earlier }] : []),
  ];
}

export function unreadIds(list: readonly Notice[]): string[] {
  return list.filter((n) => n.readAt === null).map((n) => n.id);
}

/** "2 min ago" for today, "Mon 26 Oct"-style for older ones is overkill here: reuse the relative wording. */
export function ago(n: Notice, now: Date = new Date()): string {
  return timeAgo(n.createdAt, now);
}
