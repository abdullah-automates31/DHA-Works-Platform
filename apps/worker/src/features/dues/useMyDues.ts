import { useLiveRefresh } from '@/features/live/useLiveRefresh';
import { supabase } from '@/lib/supabase';
import { useKeyedLoad } from '@/lib/useKeyedLoad';

import { parseMyDues, type MyDues } from './rules';

export type DuesState = { status: 'loading' } | { status: 'error' } | { status: 'ready'; dues: MyDues };

async function fetchMyDues(): Promise<DuesState> {
  const { data, error } = await supabase.rpc('my_dues', { p_limit: 50 });
  const dues = error ? null : parseMyDues(data);
  return dues ? { status: 'ready', dues } : { status: 'error' };
}

// My Dues for the signed-in worker (my_dues, migration 0071). It also works for a suspended worker, who pays here to be
// reactivated. The database returns the latest 50 dues and 30 payments at most, so there is nothing to page. It reloads each
// time the screen comes to the front and when a DHA notice arrives (a payment decided, a due added, a warning).
export function useMyDues() {
  const { state, reload } = useKeyedLoad('mine', fetchMyDues); // a failed reload keeps what is already on screen
  useLiveRefresh(() => void reload());

  return { state, reload };
}
