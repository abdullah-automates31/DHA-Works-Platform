import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database } from '@dha/supabase';
import { PAGE_SIZE } from '../../lib/format.ts';
import { safePath } from '../../lib/json.ts';
import { missingOrThrow } from '../../lib/status.ts';
import { parseUserCounts, parseUserDetail, parseUsers, type UserDetail } from './parse.ts';

type Client = SupabaseClient<Database>;
export type UserState = 'all' | 'active' | 'suspended' | 'closed' | 'open_reports';
export const USER_STATES: UserState[] = ['all', 'active', 'suspended', 'closed', 'open_reports'];
export const parseUserState = (v: unknown): UserState => (USER_STATES as unknown[]).includes(v) ? (v as UserState) : 'all';

/** Null when the numbers did not load: the tabs then have no number. */
export async function loadUserCounts(supabase: Client) {
  const { data, error } = await supabase.rpc('admin_users_counts');
  return error ? null : parseUserCounts(data);
}

export async function loadUsers(supabase: Client, o: { role: 'worker' | 'resident'; state: UserState; phase: number | null; q: string; page: number }) {
  const { data, error } = await supabase.rpc('admin_users_list', {
    p_role: o.role, p_state: o.state, p_phase: o.phase ?? undefined, p_search: o.q || undefined, p_limit: PAGE_SIZE, p_offset: (o.page - 1) * PAGE_SIZE,
  });
  return { ok: !error, list: parseUsers(error ? null : data) };
}

/** Null when there is no such user; throws when the person could not be loaded. */
export async function loadUserDetail(supabase: Client, id: string): Promise<UserDetail | null> {
  const [{ data, error }, codeRes, closureRes] = await Promise.all([
    supabase.rpc('admin_user_detail', { p_profile: id }),
    supabase.rpc('admin_person_code', { p_profile: id }),
    supabase.rpc('admin_user_closure', { p_profile: id }),
  ]);
  const d = error ? missingOrThrow(error) : parseUserDetail(data);
  // Without this answer an account the worker closed would be shown as a suspension, so the page says "try again" instead.
  if (d && d.accountStatus === 'suspended' && closureRes.error) throw new Error('the closure of this account could not be loaded');
  const closed = (closureRes.data as { closed_at?: unknown } | null)?.closed_at;
  return d ? { ...d, code: typeof codeRes.data === 'string' ? codeRes.data : null, closedAt: typeof closed === 'string' ? closed : null } : null;
}

/** Five-minute links to a person's documents and photo (identity documents are sensitive). */
export async function userDocUrls(supabase: Client, d: UserDetail): Promise<Record<string, string>> {
  const out: Record<string, string> = {};
  const identity = d.documents.filter((x) => x.type !== 'profile_photo' && safePath(x.path)).map((x) => x.path);
  const media = d.documents.filter((x) => x.type === 'profile_photo' && safePath(x.path)).map((x) => x.path);
  for (const [bucket, paths] of [['identity', identity], ['worker-media', media]] as const) {
    if (paths.length === 0) continue;
    const { data } = await supabase.storage.from(bucket).createSignedUrls(paths, 300);
    for (const row of data ?? []) if (row.path && row.signedUrl) out[row.path] = row.signedUrl;
  }
  return out;
}
