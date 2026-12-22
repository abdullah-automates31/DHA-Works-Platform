import { useCallback, useEffect, useState } from 'react';

import { supabase } from '@/lib/supabase';

import { CHANGE_QUOTE_COLUMNS, changeQuoteState, type ChangeQuoteState } from './changeQuote';

async function fetchChangeQuote(jobId: string): Promise<ChangeQuoteState> {
  try {
    // Row-level security returns this worker's own quotes only; the newest one is the one to change.
    return changeQuoteState(await supabase.from('quotes').select(CHANGE_QUOTE_COLUMNS).eq('job_id', jobId).order('created_at', { ascending: false }).limit(1).maybeSingle());
  } catch (thrown) {
    return changeQuoteState({ data: null, error: thrown ?? new Error('failed') });
  }
}

/**
 * The worker's sent quote, ready to be changed once, or why it cannot be. Read once per job (not again each time the screen comes to
 * the front), so the form the worker is filling in is never replaced. An answer for another job or an earlier try is ignored.
 */
export function useChangeQuote(jobId: string): { state: ChangeQuoteState; retry: () => void } {
  const [attempt, setAttempt] = useState(0);
  const wanted = `${jobId}#${attempt}`;
  const [held, setHeld] = useState<{ wanted: string; state: ChangeQuoteState }>({ wanted, state: { status: 'loading' } });

  useEffect(() => {
    let active = true;
    void fetchChangeQuote(jobId).then((state) => {
      if (active) setHeld({ wanted, state });
    });
    return () => {
      active = false;
    };
  }, [jobId, wanted]);

  const retry = useCallback(() => setAttempt((n) => n + 1), []);
  return { state: held.wanted === wanted ? held.state : { status: 'loading' }, retry };
}
