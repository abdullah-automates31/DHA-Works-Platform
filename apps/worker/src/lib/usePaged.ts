import { useFocusEffect } from 'expo-router';

import { useCallback, useEffect, useRef, useState } from 'react';

import { useReconnectWhileFocused } from './network';
import { createNewest } from './newest';

// One paging state machine for the lists that grow without bound (open jobs, my jobs, notifications):
//  - loads when the screen is shown and again every time it is shown, keeping the list on screen while it reloads;
//  - a reload fetches as many rows as the worker had already scrolled through, so the list does not jump back;
//  - a failed silent reload keeps what is shown (only a first load can end in the error state);
//  - answers land in the order they were asked: a slow old one never replaces a newer one, nor lands in another list;
//  - loadMore adds the next page, ignores taps while a page is loading, and reports a failure so the screen can
//    offer "Try again".
// `consumed` counts the rows taken from the server's paged query (not the rows shown, which merging may reduce).

export type PagedBase = { consumed: number; hasMore: boolean };
export type Paged<R extends PagedBase> = { status: 'loading' } | { status: 'error' } | ({ status: 'ready' } & R);

export function usePaged<R extends PagedBase>(options: {
  pageSize: number;
  /** The first `count` paged rows plus anything else the screen needs; null when the request failed. */
  first: (count: number) => Promise<R | null>;
  /** The next page, merged into `current`; null when the request failed. */
  more: (current: R) => Promise<R | null>;
  /** Changing this re-runs the load (for example the worker's chosen areas). */
  key?: string;
  /**
   * When `key` changes, drop what is on screen and show the loading state again (a different list, such as another tab),
   * instead of keeping the old rows while the new ones load (the same list, such as the same feed in new areas).
   */
  resetOnKey?: boolean;
}) {
  const { pageSize, first, more, key, resetOnKey } = options;
  const [data, setData] = useState<Paged<R>>({ status: 'loading' });
  const [refreshing, setRefreshing] = useState(false);
  const [loadingMore, setLoadingMore] = useState(false);
  const [moreFailed, setMoreFailed] = useState(false);
  const latest = useRef<Paged<R>>({ status: 'loading' });
  const busy = useRef(false);
  // Orders the answers of `first` (see lib/newest.ts), whoever asked: the screen coming to the front, a pull, a notice, the connection.
  const [newest] = useState(createNewest);
  // Counts the lists shown so far. A "Show more" answer asked for by an earlier list (another tab) is thrown away.
  const generation = useRef(0);
  // `first` and `more` are re-created on every render by their callers; keep the newest ones without re-running effects.
  const firstRef = useRef(first);
  const moreRef = useRef(more);
  useEffect(() => {
    firstRef.current = first;
    moreRef.current = more;
  });

  const set = useCallback((next: Paged<R>) => {
    latest.current = next;
    setData(next);
  }, []);

  // Applies a finished reload. If "Show more" finished while the reload was on its way, the list on screen already
  // holds more rows than the reload brought back; keep it (the next reload brings it up to date) instead of shrinking it.
  const apply = useCallback(
    (next: R | null, shown: number) => {
      const current = latest.current;
      if (next) {
        if (current.status === 'ready' && current.consumed > Math.max(shown, next.consumed)) return;
        set({ status: 'ready', ...next });
      } else if (current.status !== 'ready') {
        set({ status: 'error' });
      }
    },
    [set],
  );

  const loadIf = useCallback(
    async (wanted: () => boolean) => {
      const shown = latest.current.status === 'ready' ? latest.current.consumed : 0;
      const asked = newest.ask();
      const next = await firstRef.current(Math.max(pageSize, shown)).catch(() => null); // a request that throws is a failed one
      if (wanted() && newest.lands(asked, next !== null)) apply(next, shown);
    },
    [pageSize, apply, newest],
  );
  const load = useCallback(() => loadIf(() => true), [loadIf]);

  // The connection came back while this list is in front: load it again, no Try again tap needed.
  useReconnectWhileFocused(load);

  const keyShown = useRef(key);

  useFocusEffect(
    useCallback(() => {
      let active = true;
      // A different list (another tab): drop the old rows first, so the load below counts from zero instead of from how far the
      // OTHER list had been scrolled, and the old rows never show under the new tab.
      if (keyShown.current !== key) {
        keyShown.current = key;
        generation.current += 1;
        newest.forget();
        busy.current = false; // a "Show more" of the old list must not block the new one
        setLoadingMore(false);
        setMoreFailed(false);
        if (resetOnKey) set({ status: 'loading' });
      }
      void loadIf(() => active);
      return () => {
        active = false;
      };
    }, [key, resetOnKey, loadIf, newest, set]),
  );

  const refresh = useCallback(async () => {
    setRefreshing(true);
    try {
      await load();
    } finally {
      setRefreshing(false); // a failed request must never leave the pull spinner stuck
    }
  }, [load]);

  const loadMore = useCallback(async () => {
    const current = latest.current;
    if (busy.current || current.status !== 'ready' || !current.hasMore) return;
    busy.current = true;
    const asked = generation.current;
    setLoadingMore(true);
    setMoreFailed(false);
    const { status: _status, ...state } = current;
    try {
      const next = await moreRef.current(state as unknown as R);
      if (asked !== generation.current) return;
      if (next) set({ status: 'ready', ...next });
      else setMoreFailed(true);
    } catch {
      if (asked === generation.current) setMoreFailed(true);
    } finally {
      // always release the lock, or "Show more" would stay dead after one thrown request
      if (asked === generation.current) {
        busy.current = false;
        setLoadingMore(false);
      }
    }
  }, [set]);

  /** Changes the rows on screen without a request (for example marking notifications read). */
  const mutate = useCallback(
    (change: (state: R) => R) => {
      const current = latest.current;
      if (current.status !== 'ready') return;
      const { status: _status, ...state } = current;
      set({ status: 'ready', ...change(state as unknown as R) });
    },
    [set],
  );

  return { data, reload: load, refresh, refreshing, loadMore, loadingMore, moreFailed, mutate };
}
