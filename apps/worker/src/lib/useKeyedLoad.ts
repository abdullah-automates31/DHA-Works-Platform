import { useFocusEffect } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';

import { createNewest } from './newest';

type Base = { status: string };
type Loading = { status: 'loading' };
type Failed = { status: 'error' };

/**
 * Loads one thing (a job, a due) when the screen is shown and each time it is shown again.
 *  - an older, slower answer never replaces a newer one;
 *  - what was loaded for one `key` is never shown under another (job A's data under job B): the screen says "loading" instead;
 *  - a failed reload keeps what is on screen; a request that throws counts as failed.
 * `fetch` must be a stable function (declared outside the component).
 */
export function useKeyedLoad<S extends Base>(key: string, fetch: (key: string) => Promise<S | Failed>) {
  type State = S | Loading | Failed;
  const [held, setHeld] = useState<{ key: string; state: State }>({ key, state: { status: 'loading' } });
  const [newest] = useState(createNewest);
  const shownKey = useRef(key);
  useEffect(() => {
    shownKey.current = key;
  }, [key]);

  const load = useCallback(
    async (wanted: () => boolean) => {
      const asked = newest.ask();
      const next: State = await fetch(key).catch((): Failed => ({ status: 'error' }));
      if (!wanted() || shownKey.current !== key || !newest.lands(asked, next.status !== 'error')) return;
      setHeld((current) => (next.status === 'error' && current.key === key && current.state.status === 'ready' ? current : { key, state: next }));
    },
    [key, fetch, newest],
  );

  useFocusEffect(
    useCallback(() => {
      let active = true;
      void load(() => active);
      return () => {
        active = false;
      };
    }, [load]),
  );

  /** Loads again. `showLoading` puts the loading state on screen first (the "Try again" button of a failed load). */
  const reload = useCallback(
    async (showLoading = false) => {
      if (showLoading) setHeld({ key, state: { status: 'loading' } });
      await load(() => true);
    },
    [key, load],
  );

  const state: State = held.key === key ? held.state : { status: 'loading' };
  return { state, reload };
}
