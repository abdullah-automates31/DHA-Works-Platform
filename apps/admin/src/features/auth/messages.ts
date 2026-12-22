// Pure rules for the staff sign-in: what is accepted as input and what each refusal says.
// Messages are deliberately vague about WHY a sign-in failed, so the form cannot be used to learn which emails are staff.

export const GENERIC_SIGN_IN_ERROR = 'Email or password is not correct, or this account cannot use the portal.';

/** The password may well be right, but the check behind it could not be made. It says nothing about the account. */
export const SIGN_IN_UNAVAILABLE = 'Sign-in is not available right now. Try again in a minute.';

/**
 * What a refused password sign-in says. No answer (status 0 or none) or a server fault is not a wrong password;
 * every real refusal keeps the one vague message.
 */
export function signInErrorMessage(error: { status?: number | null }): string {
  const status = error.status ?? 0;
  return status === 0 || status >= 500 ? SIGN_IN_UNAVAILABLE : GENERIC_SIGN_IN_ERROR;
}

export function cleanEmail(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const v = value.trim().toLowerCase();
  return v.length <= 254 && /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(v) ? v : null;
}

export function validPassword(value: unknown): value is string {
  return typeof value === 'string' && value.length >= 1 && value.length <= 200;
}

export function cleanCode(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const v = value.replace(/\s+/g, '');
  return /^[0-9]{6}$/.test(v) ? v : null;
}

/** What the database said about a code ('ok', 'wrong', 'locked', 'expired', 'none'). Anything else counts as wrong. */
export function codeMessage(status: unknown): string {
  switch (status) {
    case 'locked':
      return 'Too many wrong codes. Ask for a new code (you can do this once a minute).';
    case 'expired':
      return 'That code has expired. Ask for a new one.';
    case 'none':
      return 'There is no open code. Ask for a new one.';
    default:
      return 'That code is not right. Check the email and try again.';
  }
}

/** What the admin-2fa function answered when asked to email a code. */
export function sendMessage(httpStatus: number): string {
  if (httpStatus === 429) return 'A code was sent a moment ago. Wait a minute, then ask again. If you asked five times this hour, try later.';
  if (httpStatus === 403 || httpStatus === 401) return 'This session cannot request a code. Sign in again.';
  return 'The code could not be sent. Try again in a minute, or ask another administrator for help.';
}
