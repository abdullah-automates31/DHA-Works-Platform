'use server';

import { headers } from 'next/headers';
import { redirect } from 'next/navigation';
import { cleanCode, cleanEmail, codeMessage, GENERIC_SIGN_IN_ERROR, sendMessage, SIGN_IN_UNAVAILABLE, signInErrorMessage, validPassword } from '@/features/auth/messages';
import { startActivity } from '@/lib/activity';
import { parseStatus, statusFailure } from '@/lib/status';
import { requestAdminCode } from '@/lib/adminCode';
import { publicEnv } from '@/lib/env';
import { requestSigninTicket, ticketsEnabled, TICKET_MESSAGES } from '@/lib/signinTicket';
import { createClient } from '@/lib/supabase/server';
import { clientIp, verifyTurnstile } from '@/lib/turnstile';

export type FormState = { error?: string; info?: string };

/** Asks the admin-2fa function to email a code. Returns an error text, or null when a code was sent. */
async function requestCode(): Promise<string | null> {
  const status = await requestAdminCode();
  return status >= 200 && status < 300 ? null : sendMessage(status || 500);
}

export async function signInAction(_prev: FormState, formData: FormData): Promise<FormState> {
  const email = cleanEmail(formData.get('email'));
  const password = formData.get('password');
  if (!email || !validPassword(password)) return { error: GENERIC_SIGN_IN_ERROR };

  // Bot check first. It never says which of the two checks failed.
  if (ticketsEnabled(process.env.ADMIN_SIGNIN_TICKETS)) {
    // Ticket mode (migration 0129): the admin-signin-ticket function checks Turnstile and writes a one-time ticket; the database refuses an
    // admin password sign-in without one. A Turnstile token works only once, so it is NOT checked here as well.
    const { url, anonKey } = publicEnv();
    const outcome = await requestSigninTicket({ fetch, url, anonKey }, email, formData.get('cf-turnstile-response'));
    if (outcome !== 'ok') return { error: TICKET_MESSAGES[outcome] };
  } else {
    // Cloudflare Turnstile, verified here on the server (the default until ticket mode is on).
    const h = await headers();
    const ip = clientIp((name) => h.get(name));
    const human = await verifyTurnstile({ fetch, secret: process.env.TURNSTILE_SECRET_KEY, nodeEnv: process.env.NODE_ENV }, formData.get('cf-turnstile-response'), ip);
    if (!human) return { error: 'Complete the security check and try again.' };
  }

  const supabase = await createClient();
  const { error } = await supabase.auth.signInWithPassword({ email, password });
  if (error) return { error: signInErrorMessage(error) };

  // Anyone who is not an admin account is signed straight back out, with the same message as a wrong password.
  // If the check itself failed (database or network trouble) the password was right: say "try again", not "wrong password".
  // Both end only the session just made (scope 'local'): the person's other devices have nothing to do with this attempt.
  const { data: status, error: statusError } = await supabase.rpc('admin_session_status');
  if (statusError || parseStatus(status) === 'not_admin') {
    await supabase.auth.signOut({ scope: 'local' });
    return { error: statusError ? SIGN_IN_UNAVAILABLE : GENERIC_SIGN_IN_ERROR };
  }
  // Start the idle clock now (the proxy ends a signed-in session that has no activity cookie).
  await startActivity();
  if (parseStatus(status) === 'verified') redirect('/dashboard');

  // Right after a password reset the mailbox was just proved with the reset code: the first password sign-in within
  // 10 minutes does not ask for the sign-in code again (migration 0069). Anything else gets the emailed code.
  const { data: skip } = await supabase.rpc('admin_verify_after_reset');
  if (skip === 'ok') redirect('/dashboard');

  const failure = await requestCode();
  redirect(failure ? `/signin/code?s=${encodeURIComponent('notsent')}` : '/signin/code');
}

export async function resendCodeAction(): Promise<FormState> {
  const supabase = await createClient();
  const { data } = await supabase.auth.getUser();
  if (!data.user) redirect('/signin');
  const failure = await requestCode();
  return failure ? { error: failure } : { info: 'A new code is on its way. It works for 10 minutes.' };
}

export async function verifyCodeAction(_prev: FormState, formData: FormData): Promise<FormState> {
  const code = cleanCode(formData.get('code'));
  if (!code) return { error: 'Enter the six-digit code from the email.' };
  const supabase = await createClient();
  const { data: user } = await supabase.auth.getUser();
  if (!user.user) redirect('/signin');
  const { data, error } = await supabase.rpc('admin_verify_code', { p_code: code });
  // A database or network fault keeps the person on this page; only a session that no longer counts goes back to sign-in.
  if (statusFailure(error) === 'unavailable') return { error: 'The code could not be checked. Try again in a minute.' };
  if (error) redirect('/signin');
  if (data === 'ok') redirect('/dashboard');
  return { error: codeMessage(data) };
}

export async function signOutAction(): Promise<void> {
  const supabase = await createClient();
  // Ends the session on the server at once, on every device (owner, 16 Dec: shared office computers). Deleting the
  // auth session also deletes its admin verification (on delete cascade), so a copied cookie stops working immediately.
  const { error } = await supabase.auth.signOut({ scope: 'global' });
  // If the server could not be reached, still clear this browser's cookies.
  if (error) await supabase.auth.signOut({ scope: 'local' });
  redirect('/signin');
}
