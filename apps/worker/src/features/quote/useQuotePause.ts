import { supabase } from '@/lib/supabase';
import { useKeyedLoad } from '@/lib/useKeyedLoad';

type Pause = { status: 'ready'; paused: boolean };

// An unanswered question counts as "not paused": the database refuses the quote anyway, with the same message.
async function fetchPause(): Promise<Pause> {
  const { data, error } = await supabase.rpc('my_quote_pause');
  return { status: 'ready', paused: !error && data === true };
}

/** Are new quotes paused because DHA dues are overdue (migrations 0142 and 0143)? Asked again each time the screen is shown. */
export function useQuotePause() {
  const { state, reload } = useKeyedLoad('mine', fetchPause);
  return { asked: state.status !== 'loading', paused: state.status === 'ready' && state.paused, reload };
}
