/**
 * The code page is reached in two ways:
 * - from the password step, which has already emailed a code;
 * - from a session whose emailed code has expired (the 2-day rule, migration 0110), which has not.
 * The second way arrives with ?s=send, so the page asks for a code itself, then reloads without the flag so a
 * refresh does not ask again.
 */
export const AUTO_SEND_FLAG = 'send';
export const CODE_PAGE_AUTO_SEND = `/signin/code?s=${AUTO_SEND_FLAG}`;

/**
 * Where to go after the automatic request. The admin-2fa answer is an HTTP status.
 * 429 also counts as sent: the database allows one code a minute, so a 429 means a code went out moments ago (another
 * tab, or a quick second visit). If the hourly limit was reached instead, "Send a new code" still explains it.
 */
export function afterAutoSend(httpStatus: number): string {
  if ((httpStatus >= 200 && httpStatus < 300) || httpStatus === 429) return '/signin/code';
  return '/signin/code?s=notsent';
}
