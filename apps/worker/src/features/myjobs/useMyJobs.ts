import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';

import { useLiveRefresh } from '@/features/live/useLiveRefresh';
import { mergeById, splitPage } from '@/lib/paging';
import { supabase } from '@/lib/supabase';
import { usePaged, type Paged } from '@/lib/usePaged';

import { firstActivePage, nextActivePage } from './activePaging';
import { isOverdue, jobKind, OVERDUE_HOURS, sortJobs, type MyJob, type MyJobsTab } from './rules';

export const MY_JOB_COLUMNS =
  'id, code, status, title, phase, lane, scheduled_start, scheduled_end, started_at, completed_at, is_mine, my_quote_status, my_quote_total, resident_name, resident_phone, plot_no, floor, cancellation_pending, cash_recorded, closure_kind, closed_at, closure_reason, closed_by_staff, closure_detail';

type Row = {
  id: string | null;
  code: string | null;
  status: string | null;
  title: string | null;
  phase: number | null;
  lane: string | null;
  scheduled_start: string | null;
  scheduled_end: string | null;
  started_at: string | null;
  completed_at: string | null;
  is_mine: boolean | null;
  my_quote_status: string | null;
  my_quote_total: number | null;
  resident_name: string | null;
  resident_phone: string | null;
  plot_no: string | null;
  floor: string | null;
  cancellation_pending: boolean | null;
  cash_recorded: boolean | null;
  closure_kind: string | null;
  closed_at: string | null;
  closure_reason: string | null;
  closed_by_staff: boolean | null;
  closure_detail: number | null;
};

export function toMyJob(r: Row): MyJob {
  return {
    id: r.id ?? '',
    code: r.code ?? '',
    status: r.status ?? '',
    title: r.title ?? '',
    phase: r.phase ?? 0,
    lane: r.lane ?? '',
    scheduledStart: r.scheduled_start,
    scheduledEnd: r.scheduled_end,
    startedAt: r.started_at,
    completedAt: r.completed_at,
    isMine: r.is_mine,
    myQuoteStatus: r.my_quote_status,
    myQuoteTotal: r.my_quote_total,
    residentName: r.resident_name,
    residentPhone: r.resident_phone,
    plotNo: r.plot_no,
    floor: r.floor,
    cancellationPending: r.cancellation_pending === true,
    cashRecorded: r.cash_recorded === true,
    closureKind: r.closure_kind === 'cancelled' || r.closure_kind === 'expired' || r.closure_kind === 'closed_no_visit' ? r.closure_kind : null,
    closedAt: r.closed_at ?? null,
    closureReason: r.closure_reason ?? null,
    closedByStaff: r.closed_by_staff === true,
    closureDetail: typeof r.closure_detail === 'number' ? r.closure_detail : null,
  };
}

/** The All tab: 20 cards, then "Show more" (owner, 3 Dec). */
export const PAGE = 20;
/** My jobs shows 20 cards; "Show more" appears only when there is a 21st (owner, 3 Dec; it was ten). */
export const TAB_PAGE = 20;

// The worker's own jobs that are still moving. They are always loaded in full, however old, so a job scheduled for
// next month never falls off the list. This set is small by nature (a worker has only a few at a time).
const IN_FLIGHT = ['accepted', 'scheduled', 'in_progress', 'completed', 'disputed'] as const;

type Page = { jobs: MyJob[]; hasMore: boolean; consumed: number };

/**
 * Everything else, newest first, a page at a time. Open, interested and quoted jobs expire within a day, so they are
 * always on the first page; older rows are history. One row more than `count` tells whether another page exists.
 */
async function fetchRecent(from: number, count: number): Promise<Page | null> {
  const { data, error } = await supabase
    .from('worker_jobs')
    .select(MY_JOB_COLUMNS)
    .order('posted_at', { ascending: false })
    .order('id', { ascending: true })
    .range(from, from + count);
  if (error) return null;
  const { rows, hasMore } = splitPage(data ?? [], count);
  return { jobs: rows.map((r) => toMyJob(r as Row)), hasMore, consumed: rows.length };
}

async function fetchInFlight(): Promise<MyJob[] | null> {
  const { data, error } = await supabase.from('worker_jobs').select(MY_JOB_COLUMNS).eq('is_mine', true).in('status', IN_FLIGHT).limit(100);
  if (error) return null;
  return (data ?? []).map((r) => toMyJob(r as Row));
}

/** `rest` is only used by the Active tab: the cards loaded but not shown yet. */
type MyJobsState = { jobs: MyJob[]; hasMore: boolean; consumed: number; rest?: MyJob[] };
export type MyJobsData = Paged<MyJobsState>;

/** Which list: one of the three tabs of My jobs, or `everything` (the Report screen, which needs every job it could report). */
export type MyJobsView = MyJobsTab | 'everything';

// worker_jobs only returns jobs this worker engaged with (interest, quote or won); the resident's name, phone and
// plot come back only for jobs this worker won. Whether the worker already entered their cash (`cash_recorded`)
// comes in the same row, so there is no second query.
async function fetchEverythingFirst(count: number): Promise<MyJobsState | null> {
  const [recent, inFlight] = await Promise.all([fetchRecent(0, count), fetchInFlight()]);
  if (!recent || !inFlight) return null;
  return { jobs: sortJobs(mergeById(inFlight, recent.jobs)), hasMore: recent.hasMore, consumed: recent.consumed };
}

async function fetchEverythingMore(current: MyJobsState): Promise<MyJobsState | null> {
  const page = await fetchRecent(current.consumed, PAGE);
  if (!page) return null;
  return { jobs: sortJobs(mergeById(current.jobs, page.jobs)), hasMore: page.hasMore, consumed: current.consumed + page.consumed };
}

// Active tab: open, interested and quoted jobs of this worker that were not turned down (they expire within a day).
async function fetchEngaged(): Promise<MyJob[] | null> {
  const { data, error } = await supabase
    .from('worker_jobs')
    .select(MY_JOB_COLUMNS)
    .in('status', ['open', 'interested', 'quoted'])
    .or('my_quote_status.is.null,my_quote_status.neq.rejected')
    .limit(100);
  if (error) return null;
  return (data ?? []).map((r) => toMyJob(r as Row));
}

async function fetchActiveFirst(count: number): Promise<MyJobsState | null> {
  const [inFlight, engaged] = await Promise.all([fetchInFlight(), fetchEngaged()]);
  if (!inFlight || !engaged) return null;
  return firstActivePage(sortJobs(mergeById(inFlight, engaged)), count);
}

// Completed tab: jobs whose cash is recorded or that were reviewed, newest first, a page at a time.
async function fetchCompletedPage(from: number, count: number): Promise<Page | null> {
  const { data, error } = await supabase
    .from('worker_jobs')
    .select(MY_JOB_COLUMNS)
    .eq('is_mine', true)
    .in('status', ['cash_collected', 'reviewed'])
    .order('completed_at', { ascending: false, nullsFirst: false })
    .order('id', { ascending: true })
    .range(from, from + count);
  if (error) return null;
  const { rows, hasMore } = splitPage(data ?? [], count);
  return { jobs: rows.map((r) => toMyJob(r as Row)), hasMore, consumed: rows.length };
}

// Completed and All keep the server's order (newest first) across pages; sorting a page by urgency would shuffle rows between pages.
async function fetchPagedFirst(view: 'completed' | 'all', count: number): Promise<MyJobsState | null> {
  return view === 'completed' ? fetchCompletedPage(0, count) : fetchRecent(0, count);
}

async function fetchPagedMore(view: 'completed' | 'all', current: MyJobsState): Promise<MyJobsState | null> {
  const page = view === 'completed' ? await fetchCompletedPage(current.consumed, TAB_PAGE) : await fetchRecent(current.consumed, TAB_PAGE);
  if (!page) return null;
  return { jobs: mergeById(current.jobs, page.jobs), hasMore: page.hasMore, consumed: current.consumed + page.consumed };
}

// Overdue tab: the worker's own scheduled jobs whose agreed time passed more than two hours ago, the longest overdue first. A job stays here until its
// status really changes (started, cancelled, closed): overdue never expires a job. The list is small by nature, so there is no paging.
async function fetchOverdue(): Promise<MyJobsState | null> {
  const cutoff = new Date(Date.now() - OVERDUE_HOURS * 3_600_000).toISOString();
  const { data, error } = await supabase
    .from('worker_jobs')
    .select(MY_JOB_COLUMNS)
    .eq('is_mine', true)
    .eq('status', 'scheduled')
    .lt('scheduled_start', cutoff)
    .order('scheduled_start', { ascending: true })
    .limit(100);
  if (error) return null;
  const jobs = (data ?? []).map((r) => toMyJob(r as Row)).filter((j) => isOverdue(jobKind(j), j.scheduledStart));
  return { jobs, hasMore: false, consumed: jobs.length };
}

/**
 * How many of the worker's visits are overdue, for the number on the Overdue tab (the tab list itself is only loaded when it is open).
 * Same rule as fetchOverdue; counts only, no rows. Reloads when the screen comes back to the front and on a new notification.
 */
export function useOverdueCount(): number {
  const [count, setCount] = useState(0);
  const load = useCallback(async () => {
    const cutoff = new Date(Date.now() - OVERDUE_HOURS * 3_600_000).toISOString();
    const { count: n, error } = await supabase
      .from('worker_jobs')
      .select('id', { count: 'exact', head: true })
      .eq('is_mine', true)
      .eq('status', 'scheduled')
      .lt('scheduled_start', cutoff);
    if (!error && n !== null) setCount(n);
  }, []);
  useFocusEffect(
    useCallback(() => {
      void load();
    }, [load]),
  );
  useLiveRefresh(() => void load());
  return count;
}

function fetchFirst(view: MyJobsView, count: number): Promise<MyJobsState | null> {
  if (view === 'overdue') return fetchOverdue();
  if (view === 'everything') return fetchEverythingFirst(count);
  if (view === 'active') return fetchActiveFirst(count);
  return fetchPagedFirst(view, count);
}

async function fetchMore(view: MyJobsView, current: MyJobsState): Promise<MyJobsState | null> {
  if (view === 'overdue') return current;
  if (view === 'everything') return fetchEverythingMore(current);
  if (view === 'active') return nextActivePage({ jobs: current.jobs, rest: current.rest ?? [] }, TAB_PAGE);
  return fetchPagedMore(view, current);
}

/**
 * Loads when the screen opens and each time it is shown again; keeps the list on screen if a reload fails. Each tab pages its OWN
 * list, 20 cards at a time, so "Show more" appears only when that tab really has more (the Active tab used to show it because
 * the unfiltered list had more rows). Changing the tab loads that tab from the start.
 */
export function useMyJobs(view: MyJobsView = 'everything') {
  const paged = usePaged<MyJobsState>({
    pageSize: view === 'everything' ? PAGE : TAB_PAGE,
    key: view,
    resetOnKey: true,
    first: (count) => fetchFirst(view, count),
    more: (current) => fetchMore(view, current),
  });
  // A notification (quote accepted, job cancelled, cash confirmed ...) means a job changed: reload quietly.
  useLiveRefresh(() => void paged.reload());
  return paged;
}
