import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';

import { useLiveRefresh } from '@/features/live/useLiveRefresh';
import { supabase } from '@/lib/supabase';

import { requestForJob, type TimeRequest } from '@/features/quote/timeRequest';

import { MY_JOB_COLUMNS, toMyJob } from './useMyJobs';
import { jobKind, type MyJob } from './rules';

export type StatusExtras = {
  interestAt: string | null;
  quoteAt: string | null;
  quoteTotal: number | null;
  materials: number; // materials in this worker's quote (a bill is needed to complete when above zero)
  billAttached: boolean; // the bill photo is already on the quote (the customer sees it in view quote)
  cashAmount: number | null; // what the worker recorded, once recorded
  cashDue: number | null; // the agreed amount from the accepted quote
  dhaFee: number; // DHA's share of that cash (migration 0071); 0 while the fee is off
  cancelRequestId: string | null; // this worker's pending cancellation request, if any (to withdraw it)
  quoteRevision: number; // price changes made so far: 0 = the sent quote can still be changed once (0044; 0085 counts time changes separately)
  timeRequest: TimeRequest | null; // the customer asked for another arrival time and waits for this worker (0085)
  quoteStatus: string | null;
  quoteId: string | null;
  busyEtaPending: boolean; // the worker still owes the customer how long the current job will take (0057)
  visitStart: string | null; // the worker's window from their quote (0044); the booking once accepted
  visitEnd: string | null;
};

export type JobStatusState =
  | { status: 'loading' }
  | { status: 'unavailable' }
  | { status: 'error' }
  | { status: 'ready'; job: MyJob; extras: StatusExtras };

async function fetchStatus(id: string): Promise<JobStatusState> {
  const base = await supabase.from('worker_jobs').select(MY_JOB_COLUMNS).eq('id', id).maybeSingle();
  if (base.error) return { status: 'error' };
  if (!base.data) return { status: 'unavailable' };
  const job = toMyJob(base.data as never);
  if (jobKind(job) === 'not_chosen') return { status: 'unavailable' }; // a rejected job cannot be opened

  // The worker's own interest, quote and cash row (row-level security lets them read only their own).
  const [interest, quote, cash, cancel, fee, requests] = await Promise.all([
    supabase.from('job_interests').select('created_at').eq('job_id', id).maybeSingle(),
    supabase.from('quotes').select('id, created_at, total, materials, status, price_revisions, visit_start, visit_end, material_bill_path, busy_eta_pending').eq('job_id', id).order('created_at', { ascending: false }).limit(1).maybeSingle(),
    supabase.from('cash_records').select('worker_amount, agreed_amount').eq('job_id', id).maybeSingle(),
    supabase.from('cancellation_requests').select('id, requester_role').eq('job_id', id).eq('status', 'pending').maybeSingle(),
    // DHA's share of this job (the worker's own; the fee is hidden from customers, so it is not a column anyone else can read)
    supabase.rpc('my_job_fee', { p_job_id: id }),
    // a waiting request for another arrival time (0085); a failed read only hides the card, it never blocks the screen
    supabase.rpc('my_time_requests'),
  ]);
  // Do not guess when an extra read failed: without the quote the screen would skip the bill prompt, and without
  // the cash row it would offer the write-once form again. A reload that fails keeps the screen already shown.
  if (interest.error || quote.error || cash.error || cancel.error) return { status: 'error' };
  // a failed fee read only hides the cash-screen note; it never blocks the job screen
  const dhaFee = fee.error ? 0 : (typeof fee.data === 'number' ? fee.data : 0);
  if (cash.data?.worker_amount !== null && cash.data?.worker_amount !== undefined) job.cashRecorded = true;
  return {
    status: 'ready',
    job,
    extras: {
      interestAt: interest.data?.created_at ?? null,
      quoteAt: quote.data?.created_at ?? null,
      quoteTotal: quote.data?.total ?? null,
      materials: quote.data?.materials ?? 0,
      billAttached: Boolean(quote.data?.material_bill_path),
      cashAmount: cash.data?.worker_amount ?? null,
      cashDue: cash.data?.agreed_amount ?? job.myQuoteTotal,
      dhaFee,
      cancelRequestId: cancel.data?.requester_role === 'worker' ? cancel.data.id : null,
      quoteRevision: quote.data?.price_revisions ?? 0,
      timeRequest: quote.data?.status === 'sent' && !requests.error ? requestForJob(requests.data as never, id) : null,
      quoteStatus: quote.data?.status ?? null,
      quoteId: quote.data?.id ?? null,
      busyEtaPending: quote.data?.status === 'sent' && quote.data?.busy_eta_pending === true,
      // Once booked the job's own window is the truth; before that the quote's offer.
      visitStart: job.scheduledStart ?? quote.data?.visit_start ?? null,
      visitEnd: job.scheduledEnd ?? quote.data?.visit_end ?? null,
    },
  };
}

export function useJobStatus(id: string): { state: JobStatusState; reload: () => Promise<void> } {
  const [state, setState] = useState<JobStatusState>({ status: 'loading' });

  useFocusEffect(
    useCallback(() => {
      let active = true;
      void fetchStatus(id).then((next) => {
        if (active) setState((current) => (next.status === 'error' && current.status === 'ready' ? current : next));
      });
      return () => {
        active = false;
      };
    }, [id]),
  );

  const reload = useCallback(async () => {
    const next = await fetchStatus(id);
    setState((current) => (next.status === 'error' && current.status === 'ready' ? current : next));
  }, [id]);

  useLiveRefresh(() => void reload());

  return { state, reload };
}
