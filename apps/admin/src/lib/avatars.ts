// Profile pictures in the portal. A picture is served through /avatar (same origin, staff only), not through a signed
// storage link: a signed link changes on every page load, so the browser could never keep the picture, and it expires
// while a page is open (a broken image). A picture's file name is new for every upload, so /avatar?p=<path> can be cached
// for a long time without ever showing an old picture.
import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database } from '@dha/supabase';
import { isUuid, safePath } from './json.ts';

/** The address the browser loads a picture from, or null when the path is missing or looks odd. */
export function avatarSrc(path: string | null | undefined): string | null {
  return safePath(path) ? `/avatar?p=${encodeURIComponent(path)}` : null;
}

/**
 * profiles.avatar_path for the people on one page, in a single call. Through admin_avatar_paths (migration 0122, staff only):
 * the portal does not read other people's profiles rows directly, so that 0123 can limit those rows to their owner.
 */
export async function loadAvatarPaths(supabase: SupabaseClient<Database>, ids: readonly (string | null | undefined)[]): Promise<Record<string, string>> {
  const unique = [...new Set(ids.filter((id): id is string => isUuid(id)))];
  if (unique.length === 0) return {};
  const { data } = await supabase.rpc('admin_avatar_paths', { p_ids: unique.slice(0, 200) });
  const out: Record<string, string> = {};
  if (!data || typeof data !== 'object' || Array.isArray(data)) return out;
  for (const [id, path] of Object.entries(data as Record<string, unknown>)) {
    if (isUuid(id) && typeof path === 'string' && safePath(path)) out[id] = path;
  }
  return out;
}

/** Same, but already turned into addresses: `{ [profileId]: '/avatar?p=...' }`. */
export async function loadAvatarSrcs(supabase: SupabaseClient<Database>, ids: readonly (string | null | undefined)[]): Promise<Record<string, string>> {
  const paths = await loadAvatarPaths(supabase, ids);
  const out: Record<string, string> = {};
  for (const [id, path] of Object.entries(paths)) {
    const src = avatarSrc(path);
    if (src) out[id] = src;
  }
  return out;
}
