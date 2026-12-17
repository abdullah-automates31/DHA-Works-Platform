'use server';

import { requireAdmin } from '@/lib/auth';
import { parseQuick, quickQuery, QUICK_MIN, NO_RESULTS, type QuickResults } from './palette';

/**
 * Quick search for the Ctrl+K palette. Like every portal action it asks requireAdmin() first (a session that is no longer a
 * verified admin is sent to sign in); the database decides again (admin_quick_search checks is_admin()) and what comes back
 * (at most 5 per group, never CNIC). The text is passed as a parameter, never built into SQL.
 */
export async function quickSearchAction(raw: string): Promise<{ ok: true; results: QuickResults } | { ok: false }> {
  const q = quickQuery(typeof raw === 'string' ? raw : '');
  if (q.length < QUICK_MIN) return { ok: true, results: NO_RESULTS };
  const { supabase } = await requireAdmin();
  const { data, error } = await supabase.rpc('admin_quick_search', { p_q: q });
  return error ? { ok: false } : { ok: true, results: parseQuick(data) };
}
