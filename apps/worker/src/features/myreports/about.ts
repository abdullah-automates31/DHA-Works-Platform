// Pure rules for the "About me" side of My reports (unit tested): turns what my_reports_about_me() returns (migration 0099)
// into what the screen shows. The database sends only the category, the job, a plain status, the outcome and, for a warning or a
// suspension, the text staff wrote for the worker. It never sends who complained, what they wrote, photos or staff notes, so nothing
// of that can appear here. A complaint is only listed once staff have opened it (Under review) or closed it.
import { t } from '../../i18n/index.ts';
import { dateText, type ChipTone } from './rules.ts';

export type AboutStatus = 'under_review' | 'resolved';
export type AboutOutcome = 'no_action' | 'warning' | 'suspended';

export type AboutReport = {
  id: string;
  code: string;
  kind: string;
  status: AboutStatus;
  outcome: AboutOutcome | null;
  staffMessage: string; // only for a warning or a suspension; empty otherwise
  jobCode: string;
  jobTitle: string;
  systemGenerated: boolean; // raised automatically from a low rating
  createdAt: string;
  updatedAt: string;
  resolvedAt: string | null;
};

export type AboutPage = { total: number; reports: AboutReport[] };

function str(value: unknown): string {
  return typeof value === 'string' ? value : '';
}

/** Reads the answer of my_reports_about_me(). A row that does not look right is skipped, never guessed at. */
export function parseAboutReports(json: unknown): AboutPage | null {
  if (json === null || typeof json !== 'object' || Array.isArray(json)) return null;
  const o = json as { total?: unknown; rows?: unknown };
  if (!Array.isArray(o.rows)) return null;
  const reports: AboutReport[] = [];
  for (const raw of o.rows) {
    if (raw === null || typeof raw !== 'object') continue;
    const r = raw as Record<string, unknown>;
    const status = r.status === 'under_review' || r.status === 'resolved' ? r.status : null;
    if (!status || !str(r.id) || !str(r.created_at)) continue;
    const outcome: AboutOutcome | null =
      status !== 'resolved' ? null : r.outcome === 'warning' ? 'warning' : r.outcome === 'suspended' ? 'suspended' : 'no_action';
    reports.push({
      id: str(r.id),
      code: str(r.code),
      kind: str(r.kind),
      status,
      outcome,
      staffMessage: outcome === 'warning' || outcome === 'suspended' ? str(r.staff_message).trim() : '',
      jobCode: str(r.job_code),
      jobTitle: str(r.job_title),
      systemGenerated: r.system_generated === true,
      createdAt: str(r.created_at),
      updatedAt: str(r.updated_at) || str(r.created_at),
      resolvedAt: str(r.resolved_at) || null,
    });
  }
  return { total: typeof o.total === 'number' && Number.isFinite(o.total) ? o.total : reports.length, reports };
}

export type AboutView = { label: string; hint: string; action: string; tone: ChipTone };

/** The status words, the one-line explanation and whether the worker has to do anything. */
export function describeAbout(r: Pick<AboutReport, 'status' | 'outcome'>): AboutView {
  if (r.status === 'under_review') {
    return { label: t('aboutReports.underReview'), hint: t('aboutReports.hintReview'), action: t('aboutReports.actionReview'), tone: 'inProgress' };
  }
  if (r.outcome === 'warning') {
    return { label: t('aboutReports.warning'), hint: t('aboutReports.hintWarning'), action: t('aboutReports.actionWarning'), tone: 'wait' };
  }
  if (r.outcome === 'suspended') {
    return { label: t('aboutReports.suspended'), hint: t('aboutReports.hintSuspended'), action: t('aboutReports.actionSuspended'), tone: 'wait' };
  }
  return { label: t('aboutReports.noAction'), hint: t('aboutReports.hintNoAction'), action: t('aboutReports.actionNone'), tone: 'done' };
}

/** The category of the complaint, as the worker should read it. An unknown category reads as "Other". */
export function aboutKindLabel(kind: string): string {
  switch (kind) {
    case 'rude_damage':
      return t('aboutReports.kinds.rude_damage');
    case 'unsafe':
      return t('aboutReports.kinds.unsafe');
    case 'no_show':
      return t('aboutReports.kinds.no_show');
    case 'cash_price':
      return t('aboutReports.kinds.cash_price');
    case 'poor_work':
      return t('aboutReports.kinds.poor_work');
    default:
      return t('aboutReports.kinds.other');
  }
}

/** "Job DW-2807: Fix the tap"; the code or the title alone when one of them is missing; empty when both are. */
export function jobReference(r: Pick<AboutReport, 'jobCode' | 'jobTitle'>): string {
  if (r.jobCode && r.jobTitle) return t('aboutReports.jobRef', { code: r.jobCode, job: r.jobTitle });
  return r.jobCode || r.jobTitle;
}

/** "Opened 14 Nov 2026". */
export function openedLine(r: Pick<AboutReport, 'createdAt'>): string {
  return t('aboutReports.opened', { date: dateText(r.createdAt) });
}
