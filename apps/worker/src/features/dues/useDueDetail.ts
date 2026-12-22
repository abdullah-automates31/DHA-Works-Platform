import { supabase } from '@/lib/supabase';
import { useKeyedLoad } from '@/lib/useKeyedLoad';

import { parseDueDetail, type DueDetail } from './rules';

export type DueDetailState = { status: 'loading' } | { status: 'error' } | { status: 'missing' } | { status: 'ready'; detail: DueDetail };

async function fetchDueDetail(id: string): Promise<DueDetailState> {
  const { data, error } = await supabase.rpc('my_due_detail', { p_due: id });
  // a due that is not this worker's (or was removed) is a plain refusal; anything else is a failed load
  if (error) return { status: error.message.includes('not found') ? 'missing' : 'error' };
  const detail = parseDueDetail(data);
  return detail ? { status: 'ready', detail } : { status: 'error' };
}

// One due in full (my_due_detail, migration 0074): the job behind it, what was quoted, the fee, what the worker earned and how
// much of it is paid. Reloads each time the screen comes to the front (after paying, a confirmation changes it).
export function useDueDetail(id: string) {
  return useKeyedLoad(id, fetchDueDetail);
}
