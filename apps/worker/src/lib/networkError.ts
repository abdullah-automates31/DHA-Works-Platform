// Did the request fail to reach the server (no internet, a timeout, a cut connection)? The one answer for every form, so the
// worker reads "could not reach the server" and not "something went wrong". Covers what React Native's fetch throws and what the
// Supabase database, storage and auth clients turn it into.
const NAMES = ['TypeError', 'AbortError', 'TimeoutError', 'AuthRetryableFetchError'];
const WORDS = /network|fetch|time(d)?[ -]?out|\babort|connection (was )?(lost|refused|reset|closed|failed|error)|internet connection|gateway|socket/i;

export function isNetworkError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const e = error as { name?: unknown; message?: unknown; code?: unknown };
  // A five-character SQLSTATE means the database answered, whatever its words are ("canceling statement due to statement timeout").
  if (typeof e.code === 'string' && /^[0-9A-Z]{5}$/.test(e.code)) return false;
  if (typeof e.name === 'string' && NAMES.includes(e.name)) return true;
  return typeof e.message === 'string' && WORDS.test(e.message);
}
