// Jobs, job detail and cancellation requests (migration 0041).
import { dateOnly, dateTime, rupees, timeOnly } from '../../lib/format.ts';
import { arr, bool, int, isUuid, num, obj, page, str, strs } from '../../lib/json.ts';

export type JobRow = {
  id: string; code: string; title: string; status: string; phase: number; category: string; updatedAt: string;
  residentName: string; workerName: string | null; quoteTotal: number | null; openReports: number; cancelPending: boolean; underReview: string | null;
};

export function parseJobs(json: unknown) {
  return page<JobRow>(json, (r) => {
    if (!isUuid(r.id) || !str(r.code) || !str(r.status) || !str(r.updated_at)) return null;
    return {
      id: r.id, code: r.code as string, title: str(r.title) ?? '', status: r.status as string, phase: int(r.phase), category: str(r.category) ?? '',
      updatedAt: r.updated_at as string, residentName: str(r.resident_name) ?? 'Unknown', workerName: str(r.worker_name), quoteTotal: num(r.quote_total),
      openReports: int(r.open_reports), cancelPending: bool(r.cancel_pending), underReview: str(r.under_review_reason),
    };
  });
}

export type JobCounts = { total: number; byStatus: Record<string, number>; cancellationsPending: number };

export function parseJobCounts(json: unknown): JobCounts {
  const o = obj(json) ?? {};
  const by: Record<string, number> = {};
  for (const [k, v] of Object.entries(obj(o.by_status) ?? {})) if (num(v) !== null) by[k] = num(v) as number;
  return { total: int(o.total), byStatus: by, cancellationsPending: int(o.cancellations_pending) };
}

export type JobDetail = {
  job: {
    id: string; code: string; title: string; description: string; status: string; urgency: string; preferredDate: string | null;
    windowFrom: string | null; windowTo: string | null; scheduledStart: string | null; scheduledEnd: string | null; postedAt: string | null;
    startedAt: string | null; completedAt: string | null; createdAt: string; underReview: string | null; stuckSince: string | null; stuckReason: string | null;
    cancelReason: string | null; cancelledByName: string | null; category: string; phase: number; lane: string; plotNo: string | null; floor: string | null; voicePath: string | null;
  };
  photos: string[];
  resident: { id: string; name: string; phone: string | null; verified: boolean; accountStatus: string } | null;
  worker: { id: string; name: string; phone: string | null; accountStatus: string; ratingAvg: number | null; ratingCount: number; jobsDone: number; category: string | null } | null;
  quote: { labour: number; materials: number; materialsNote: string | null; otherAmount: number; total: number; sentAt: string | null; decidedAt: string | null } | null;
  cash: { agreed: number; workerAmount: number | null; workerRecordedAt: string | null; workerReason: string | null; residentAmount: number | null; residentConfirmedAt: string | null; matched: boolean | null; quoteDifference: number | null } | null;
  counts: { interested: number; quotes: number };
  events: { type: string; at: string; actorName: string | null }[];
  reports: { id: string; code: string; kind: string; status: string; createdAt: string; reporterRole: string }[];
  cancellations: { id: string; status: string; requesterRole: string; requesterName: string; reasonCode: string; details: string | null; createdAt: string; decisionNote: string | null }[];
};

export function parseJobDetail(json: unknown): JobDetail | null {
  const o = obj(json);
  const j = obj(o?.job);
  if (!o || !j || !isUuid(j.id) || !str(j.status)) return null;
  const res = obj(o.resident);
  const wk = obj(o.worker);
  const q = obj(o.quote);
  const c = obj(o.cash);
  const counts = obj(o.counts);
  return {
    job: {
      id: j.id, code: str(j.code) ?? '', title: str(j.title) ?? '', description: str(j.description) ?? '', status: j.status as string, urgency: str(j.urgency) ?? 'asap',
      preferredDate: str(j.preferred_date), windowFrom: str(j.window_from), windowTo: str(j.window_to), scheduledStart: str(j.scheduled_start), scheduledEnd: str(j.scheduled_end),
      postedAt: str(j.posted_at), startedAt: str(j.started_at), completedAt: str(j.completed_at), createdAt: str(j.created_at) ?? new Date(0).toISOString(),
      underReview: str(j.under_review_reason), stuckSince: str(j.stuck_since), stuckReason: str(j.stuck_reason), cancelReason: str(j.cancel_reason),
      cancelledByName: str(j.cancelled_by_name), category: str(j.category) ?? '', phase: int(j.phase), lane: str(j.lane) ?? '', plotNo: str(j.plot_no), floor: str(j.floor), voicePath: str(j.voice_note_path),
    },
    photos: strs(o.photos),
    resident: res && isUuid(res.id) ? { id: res.id, name: str(res.name) ?? 'Unknown', phone: str(res.phone), verified: bool(res.verified), accountStatus: str(res.account_status) ?? 'active' } : null,
    worker: wk && isUuid(wk.id) ? { id: wk.id, name: str(wk.name) ?? 'Unknown', phone: str(wk.phone), accountStatus: str(wk.account_status) ?? 'active', ratingAvg: num(wk.rating_avg), ratingCount: int(wk.rating_count), jobsDone: int(wk.jobs_done), category: str(wk.category) } : null,
    quote: q ? { labour: int(q.labour), materials: int(q.materials), materialsNote: str(q.materials_note), otherAmount: int(q.other_amount), total: int(q.total), sentAt: str(q.sent_at), decidedAt: str(q.decided_at) } : null,
    cash: c ? { agreed: int(c.agreed_amount), workerAmount: num(c.worker_amount), workerRecordedAt: str(c.worker_recorded_at), workerReason: str(c.worker_reason), residentAmount: num(c.resident_amount), residentConfirmedAt: str(c.resident_confirmed_at), matched: typeof c.matched === 'boolean' ? c.matched : null, quoteDifference: num(c.quote_difference) } : null,
    counts: { interested: int(counts?.interested), quotes: int(counts?.quotes) },
    events: arr(o.events).flatMap((raw) => {
      const e = obj(raw);
      return e && str(e.type) && str(e.at) ? [{ type: e.type as string, at: e.at as string, actorName: str(e.actor_name) }] : [];
    }),
    reports: arr(o.reports).flatMap((raw) => {
      const r = obj(raw);
      return r && isUuid(r.id) && str(r.kind) ? [{ id: r.id, code: str(r.code) ?? '', kind: r.kind as string, status: str(r.status) ?? 'new', createdAt: str(r.created_at) ?? '', reporterRole: str(r.reporter_role) ?? '' }] : [];
    }),
    cancellations: arr(o.cancellations).flatMap((raw) => {
      const x = obj(raw);
      return x && isUuid(x.id) ? [{ id: x.id, status: str(x.status) ?? 'pending', requesterRole: str(x.requester_role) ?? '', requesterName: str(x.requester_name) ?? 'Unknown', reasonCode: str(x.reason_code) ?? 'other', details: str(x.details), createdAt: str(x.created_at) ?? '', decisionNote: str(x.decision_note) }] : [];
    }),
  };
}

/** The events the database writes when a job closes: by staff, by the customer, after 24 hours without a booking, or because nobody visited. */
const CLOSING_EVENTS = ['cancelled_by_staff', 'cancelled', 'expired', 'closed_no_visit'];

/** When a cancelled or expired job closed; null when no such event is on record. */
export function closedAt(events: readonly { type: string; at: string }[]): string | null {
  return events.filter((e) => CLOSING_EVENTS.includes(e.type)).at(-1)?.at ?? null;
}

/** Migration 0102, admin_job_money: every quote on a job with its DHA fee, and the DHA due of the accepted worker. Staff only. */
export type MoneyQuote = {
  id: string; workerId: string | null; workerName: string; status: string; accepted: boolean; held: boolean;
  labour: number; materials: number; otherAmount: number; total: number; dhaFee: number; revisions: number;
  sentAt: string | null; decidedAt: string | null; rejectReason: string | null;
};
export type MoneyDue = {
  amount: number; paid: number; remaining: number; accruedAt: string | null; dueAt: string | null; waived: boolean;
  waivedAt: string | null; waiveReason: string | null; status: 'due' | 'overdue' | 'paid' | 'waived';
};
export type JobMoney = { quotes: MoneyQuote[]; due: MoneyDue | null };

const DUE_STATUSES = ['due', 'overdue', 'paid', 'waived'] as const;

export function parseJobMoney(json: unknown): JobMoney | null {
  const o = obj(json);
  if (!o) return null;
  const d = obj(o.due);
  const status = d ? DUE_STATUSES.find((s) => s === d.status) : undefined;
  return {
    quotes: arr(o.quotes).flatMap((raw) => {
      const q = obj(raw);
      if (!q || !isUuid(q.id) || !str(q.status)) return [];
      return [{
        id: q.id, workerId: isUuid(q.worker_id) ? q.worker_id : null, workerName: str(q.worker_name) ?? 'Unknown', status: q.status as string,
        accepted: bool(q.accepted), held: bool(q.held), labour: int(q.labour), materials: int(q.materials), otherAmount: int(q.other_amount),
        total: int(q.total), dhaFee: int(q.dha_fee), revisions: int(q.revisions), sentAt: str(q.sent_at), decidedAt: str(q.decided_at), rejectReason: str(q.reject_reason),
      }];
    }),
    due: d && status ? {
      amount: int(d.amount), paid: int(d.paid), remaining: int(d.remaining), accruedAt: str(d.accrued_at), dueAt: str(d.due_at), waived: bool(d.waived),
      waivedAt: str(d.waived_at), waiveReason: str(d.waive_reason), status,
    } : null,
  };
}

const QUOTE_STATUS_TEXT: Record<string, string> = {
  sent: 'Waiting for the customer', accepted: 'Accepted', rejected: 'Rejected by the customer', withdrawn: 'Withdrawn',
  expired: 'Expired', not_selected: 'Another worker was chosen',
};

/** What a quote's state is called on the job page. A held quote has not reached the customer yet (the worker owes a finish time). */
export function quoteStatusText(q: Pick<MoneyQuote, 'status' | 'held'>): string {
  if (q.held && q.status === 'sent') return 'Held, waiting for the worker’s finish time';
  return QUOTE_STATUS_TEXT[q.status] ?? q.status.replace(/_/g, ' ');
}

/** Words for the due card. `fee` is the accepted quote's fee; `due` is null until the worker has recorded the cash. */
export function dueSummaryText(fee: number, due: MoneyDue | null, cashRecorded: boolean): string {
  if (fee <= 0) return 'No DHA fee on this job.';
  if (!due) return cashRecorded ? 'No due was created.' : 'The fee becomes a due when the worker records the cash.';
  if (due.status === 'waived') return 'This due was waived by staff.';
  if (due.status === 'paid') return 'Paid in full.';
  return `${rupees(due.remaining)} still to pay${due.status === 'overdue' ? ' (overdue)' : ''}.`;
}

export type LiveJob = { id: string; code: string; title: string; status: string; scheduledStart: string | null; startedAt: string | null; residentName: string; alreadyFlagged: boolean; overdue: boolean };

/** Migration 0102, admin_worker_live_jobs: the jobs suspending a worker flags for staff. */
export function parseLiveJobs(json: unknown): LiveJob[] {
  return arr(json).flatMap((raw) => {
    const r = obj(raw);
    if (!r || !isUuid(r.id) || !str(r.status)) return [];
    return [{
      id: r.id, code: str(r.code) ?? '', title: str(r.title) ?? '', status: r.status as string, scheduledStart: str(r.scheduled_start), startedAt: str(r.started_at),
      residentName: str(r.resident_name) ?? 'Unknown', alreadyFlagged: bool(r.already_flagged), overdue: bool(r.overdue),
    }];
  });
}

export type CancellationRow = {
  id: string; status: string; requesterRole: string; requesterName: string; reasonCode: string; details: string | null; createdAt: string; decidedAt: string | null;
  decisionNote: string | null; jobId: string; jobCode: string; jobTitle: string; jobStatus: string; phase: number;
};

export function parseCancellations(json: unknown) {
  return page<CancellationRow>(json, (r) => {
    if (!isUuid(r.id) || !isUuid(r.job_id) || !str(r.created_at)) return null;
    return {
      id: r.id, status: str(r.status) ?? 'pending', requesterRole: str(r.requester_role) ?? '', requesterName: str(r.requester_name) ?? 'Unknown', reasonCode: str(r.reason_code) ?? 'other',
      details: str(r.details), createdAt: r.created_at as string, decidedAt: str(r.decided_at), decisionNote: str(r.decision_note), jobId: r.job_id,
      jobCode: str(r.job_code) ?? '', jobTitle: str(r.job_title) ?? '', jobStatus: str(r.job_status) ?? '', phase: int(r.phase),
    };
  });
}

/** Migration 0105, admin_job_schedule: what the customer asked for, the time each worker proposed, every request for another time and its answer, the agreed time and the overdue state. Staff only. */
export type ScheduleRequest = {
  round: number; from: string | null; to: string | null; status: 'pending' | 'accepted' | 'countered' | 'declined';
  responseTime: string | null; askedAt: string | null; answeredAt: string | null;
};
export type ScheduleQuote = {
  id: string; workerName: string; status: string; accepted: boolean; proposedStart: string | null; visitStart: string | null;
  revision: number; requests: ScheduleRequest[];
};
export type JobSchedule = {
  preferredDate: string | null; windowFrom: string | null; windowTo: string | null; urgency: string | null; agreedStart: string | null;
  overdue: { since: string | null; minutes: number } | null; quotes: ScheduleQuote[];
};

const REQUEST_STATUSES = ['pending', 'accepted', 'countered', 'declined'] as const;

export function parseJobSchedule(json: unknown): JobSchedule | null {
  const o = obj(json);
  if (!o) return null;
  const req = obj(o.requested);
  const agreed = obj(o.agreed);
  const od = obj(o.overdue);
  return {
    preferredDate: str(req?.preferred_date), windowFrom: str(req?.window_from), windowTo: str(req?.window_to), urgency: str(req?.urgency),
    agreedStart: str(agreed?.start),
    overdue: od ? { since: str(od.since), minutes: int(od.minutes) } : null,
    quotes: arr(o.quotes).flatMap((raw) => {
      const q = obj(raw);
      if (!q || !isUuid(q.id) || !str(q.status)) return [];
      const requests = arr(q.requests).flatMap((rr) => {
        const r = obj(rr);
        const status = r ? REQUEST_STATUSES.find((s) => s === r.status) : undefined;
        if (!r || !status) return [];
        return [{ round: int(r.round), from: str(r.from), to: str(r.to), status, responseTime: str(r.response_time), askedAt: str(r.asked_at), answeredAt: str(r.answered_at) }];
      });
      return [{
        id: q.id, workerName: str(q.worker_name) ?? 'Unknown', status: q.status as string, accepted: bool(q.accepted),
        proposedStart: str(q.proposed_start), visitStart: str(q.visit_start), revision: int(q.revision), requests,
      }];
    }),
  };
}

/** "Overdue by 3 hours" or "Overdue by 1 day": counted from the agreed start, like the worker app. */
export function overdueByText(minutes: number): string {
  const hours = Math.floor(Math.max(minutes, 0) / 60);
  if (hours >= 24) {
    const days = Math.floor(hours / 24);
    return `Overdue by ${days} day${days === 1 ? '' : 's'}`;
  }
  return `Overdue by ${hours} hour${hours === 1 ? '' : 's'}`;
}

/** What the customer asked for. Since 0085 the customer picks only the day; an old job may carry a time or no day at all. */
export function requestedVisitText(s: Pick<JobSchedule, 'preferredDate' | 'windowFrom' | 'windowTo'>): string {
  if (!s.preferredDate) return 'No day chosen';
  const day = dateOnly(s.preferredDate);
  if (!s.windowFrom) return `${day} (day only, the worker proposes the time)`;
  return `${day}, ${s.windowFrom.slice(0, 5)}${s.windowTo ? ` to ${s.windowTo.slice(0, 5)}` : ''}`;
}

/** The time or window the customer asked the worker for. */
export function timeAskText(r: Pick<ScheduleRequest, 'from' | 'to'>): string {
  if (!r.from) return '-';
  return r.to ? `${dateTime(r.from)} to ${timeOnly(r.to)}` : dateTime(r.from);
}

/** The worker's answer to a request for another time. */
export function timeAnswerText(r: Pick<ScheduleRequest, 'status' | 'responseTime' | 'answeredAt'>): string {
  const when = r.answeredAt ? ` (${dateTime(r.answeredAt)})` : '';
  if (r.status === 'pending') return 'Waiting for the worker to answer';
  if (r.status === 'accepted') return `The worker accepted${r.responseTime ? ` ${dateTime(r.responseTime)}` : ''}${when}`;
  if (r.status === 'countered') return `The worker suggested ${r.responseTime ? dateTime(r.responseTime) : 'another time'}${when}`;
  return `The worker declined, so the quote was withdrawn${when}`;
}
