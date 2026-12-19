// One-time sign-in ticket (migration 0129, supabase/functions/admin-signin-ticket, docs/ADMIN-SIGNIN-TICKET-PLAN.md).
//
// When the server setting ADMIN_SIGNIN_TICKETS is "on", the portal no longer checks Turnstile itself: it hands the visitor's Turnstile token and
// the e-mail address to the admin-signin-ticket function, which checks Cloudflare and writes a ticket (60 seconds, single use). A Turnstile
// token can be checked only ONCE, so the portal must not check it as well. The database hook then refuses an admin password sign-in that has
// no ticket, so calling Supabase's sign-in address directly no longer skips the check.
//
// Off (the default) = exactly the old behaviour. Turn it on only after the function is deployed and the hook is enabled (the plan lists the order).

export function ticketsEnabled(setting: string | undefined): boolean {
  return setting === 'on';
}

export type TicketOutcome = 'ok' | 'check_failed' | 'limit' | 'error';

/** What the function's HTTP status means. Anything unexpected is an error, never a pass. */
export function ticketOutcome(http: number): TicketOutcome {
  if (http === 200) return 'ok';
  if (http === 403) return 'check_failed';
  if (http === 429) return 'limit';
  return 'error';
}

export const TICKET_MESSAGES: Record<Exclude<TicketOutcome, 'ok'>, string> = {
  check_failed: 'Complete the security check and try again.',
  limit: 'Too many sign-in attempts. Wait a few minutes and try again.',
  error: 'Sign-in is not available right now. Try again in a minute.',
};

export async function requestSigninTicket(
  deps: { fetch: typeof fetch; url: string; anonKey: string },
  email: string,
  turnstileToken: unknown,
): Promise<TicketOutcome> {
  try {
    const res = await deps.fetch(`${deps.url}/functions/v1/admin-signin-ticket`, {
      method: 'POST',
      headers: { apikey: deps.anonKey, authorization: `Bearer ${deps.anonKey}`, 'content-type': 'application/json' },
      body: JSON.stringify({ email, turnstile: typeof turnstileToken === 'string' ? turnstileToken : '' }),
      cache: 'no-store',
      signal: AbortSignal.timeout(15_000),
    });
    return ticketOutcome(res.status);
  } catch {
    return 'error';
  }
}
