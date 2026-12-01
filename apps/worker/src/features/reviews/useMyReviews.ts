import { useCallback, useEffect, useRef, useState } from 'react';

import { supabase } from '@/lib/supabase';

import { mayHaveMore, PAGE_SIZE, parseMyReviews, type ReviewRow, type ReviewSummary } from './rules';

export type MyReviewsState =
  | { status: 'loading' }
  | { status: 'error' }
  | { status: 'ready'; summary: ReviewSummary; rows: ReviewRow[]; hasMore: boolean; loadingMore: boolean; moreFailed: boolean };

/**
 * The worker's own stars (my_reviews, migration 0090), a page at a time. The database sends no comment and no customer detail,
 * and parseMyReviews copies only the fields the screen shows. The summary is recomputed by the first page each time.
 */
export function useMyReviews() {
  const [state, setState] = useState<MyReviewsState>({ status: 'loading' });
  const busy = useRef(false);

  const firstPage = useCallback(async (): Promise<MyReviewsState> => {
    const { data, error } = await supabase.rpc('my_reviews', { p_limit: PAGE_SIZE, p_offset: 0 });
    if (error) return { status: 'error' };
    const parsed = parseMyReviews(data);
    return { status: 'ready', summary: parsed.summary, rows: parsed.rows, hasMore: mayHaveMore(parsed.rows.length), loadingMore: false, moreFailed: false };
  }, []);

  useEffect(() => {
    let active = true;
    void firstPage().then((next) => {
      if (active) setState(next);
    });
    return () => {
      active = false;
    };
  }, [firstPage]);

  const load = useCallback(async () => {
    setState({ status: 'loading' });
    setState(await firstPage());
  }, [firstPage]);

  const loadMore = useCallback(async () => {
    if (busy.current || state.status !== 'ready' || !state.hasMore) return;
    busy.current = true;
    const offset = state.rows.length;
    setState({ ...state, loadingMore: true, moreFailed: false });
    const { data, error } = await supabase.rpc('my_reviews', { p_limit: PAGE_SIZE, p_offset: offset });
    busy.current = false;
    setState((current) => {
      if (current.status !== 'ready') return current;
      if (error) return { ...current, loadingMore: false, moreFailed: true };
      const next = parseMyReviews(data).rows;
      const seen = new Set(current.rows.map((r) => r.id));
      return { ...current, rows: [...current.rows, ...next.filter((r) => !seen.has(r.id))], hasMore: mayHaveMore(next.length), loadingMore: false, moreFailed: false };
    });
  }, [state]);

  return { state, reload: load, loadMore };
}
