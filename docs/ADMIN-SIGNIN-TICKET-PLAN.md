# Admin sign-in ticket protection (option A): plan, tests, rollout (19 Dec 2026)

> **Where it stands (23 Dec 2026):** the "nothing is switched on" below was true on 19 Dec. On 20 Dec the owner switched it on for DEV: `ADMIN_SIGNIN_TICKETS=on` in Vercel and the Custom Access Token hook in Supabase. **Still not confirmed: a password sign-in with the hook on.** On 23 Dec DEV holds one ticket and none was used, so nobody has signed in with the password since. At the next sign-in check that `admin_signin_tickets.used_at` is filled. Way back: switch the hook off in the dashboard.

Status: **built and tested in isolation. NOTHING IS SWITCHED ON.** Migration 0129 is on the hosted TEST project only (not on DEV). The Edge Function
is not deployed. The Supabase hook is not enabled in any dashboard. The portal setting `ADMIN_SIGNIN_TICKETS` is empty (off), so sign-in behaves exactly as before.
Owner decision (19 Dec): "A, approved in principle: design and implement the one-time ticket with server-side validation and single-use enforcement; first
the plan, security tests and an authentication regression suite; test in isolation before any rollout; do not weaken existing protections or break legitimate sign-in."
Background and the other options: docs/ADMIN-SIGNIN-ABUSE-PROPOSAL.md.

## 1. The problem, in one paragraph
The Turnstile check lives in the portal. Someone who already holds an admin's password can call Supabase's own sign-in address, skip Turnstile, then ask for
emailed codes and use up the real admin's wrong-code allowance (a lock-out of up to one hour; it is never a way in: the emailed code is still needed).
Supabase's CAPTCHA switch is project-wide and would also block the worker and customer apps, so it stays off.

## 2. The design
1. **Ticket table** `public.admin_signin_tickets` (RLS on, no privileges for app roles): `email_hash` (SHA-256 of the lower-cased e-mail; the address is never stored), `created_at`, `expires_at` (60 s), `used_at`.
2. **Edge Function `admin-signin-ticket`** (public, `verify_jwt = false`): checks the Cloudflare Turnstile token ITSELF, then calls `admin_signin_ticket_issue(email)` (service role only). It returns `{status:"ok"}` for any address, so it never says whether an address is an admin. 20 tickets an hour per address.
3. **Database hook `public.custom_access_token_hook(event)`** (Supabase "Custom Access Token" hook): runs whenever Supabase issues a token. It acts ONLY when `authentication_method = 'password'` AND the user's profile role is `admin`. Then it needs a live (unused, not expired) ticket for that address, consumes it (`for update skip locked`, single use) and lets the sign-in go on; with no ticket it returns a 403. (It also tries to write the audit row `admin_signin_refused_no_ticket`, but see section 7: Supabase Auth rolls that write back, so a refused sign-in is visible in the Supabase Auth logs, not in our audit log.)
4. **Portal** (`signin/actions.ts`): when `ADMIN_SIGNIN_TICKETS=on` the portal asks the function for a ticket INSTEAD of checking Turnstile itself (a Turnstile token works once, so only one place may check it), then calls `signInWithPassword`. When off (default) nothing changes.

What is NOT touched: worker and customer sign-in (phone code, `otp`), token refresh, recovery (password reset), magic link, any non-admin account, the emailed second factor, the 2-day session, the Vercel rate limit, Supabase's own rate limits.

**Failure policy (decided, tested):** an unexpected internal error inside the hook lets the sign-in through (breaking worker or customer sign-in is worse, and an admin password alone still opens nothing). A confirmed admin password sign-in without a ticket is refused.

**Accepted limits:** (a) a ticket is bound to the e-mail address, not to the browser: an attacker with the password who also solves one Turnstile can still sign in once per solve (a person, not a script; same as the portal today). (b) A ticket issued for an address can be used by the first password sign-in for that address within 60 seconds, including one from a different place. Both are small windows; a stolen password alone no longer works through Supabase's address.

## 3. What was built (all in this repository, none applied beyond TEST)
| Part | File |
| --- | --- |
| Migration 0129 | `supabase/migrations/20261219120000_admin_signin_tickets.sql` |
| Database tests | `supabase/tests/admin_signin_tickets.test.sql` |
| Edge Function + deno tests | `supabase/functions/admin-signin-ticket/` (`handler.ts`, `index.ts`, `handler_test.ts`) |
| Function config (not deployed) | `supabase/config.toml` `[functions.admin-signin-ticket]` (`verify_jwt = false`) |
| Portal switch + tests | `apps/admin/src/lib/signinTicket.ts`, `signinTicket.test.ts`, `app/signin/actions.ts`, `.env.example` |
| Types | `packages/supabase/database.types.ts` (from TEST) |

## 4. Security tests (proved able to fail)
`admin_signin_tickets.test.sql` calls the hook with the same event shape Supabase sends. the checks. It was also run against a deliberately broken hook that lets everything through: **7 checks failed**, so the suite does catch a hook that does not enforce. Covered:
- privileges: anon and signed-in users cannot issue tickets or run the hook; only `service_role` issues and only `supabase_auth_admin` runs the hook; nobody can read the table; RLS is on;
- issuing: stores only a 64-character hash; 60-second life; case and spaces ignored; the same answer for an unknown address; empty or over-long address refused; 20 an hour; old rows deleted;
- admin password: with a live ticket it goes through and the claims come back unchanged; the ticket is single use; a second sign-in is refused (403); another address's ticket never works; an expired ticket never works; two tickets allow exactly two sign-ins; a refusal called directly writes an audit row without an address (not kept in a real sign-in, section 7);
- never touched: worker and resident password, worker and resident phone code, and for an admin: token refresh, recovery, otp, magic link, totp (none of them uses up a ticket);
- odd events (empty, no user, bad id, null, unknown user, null method) are returned unchanged and never raise an error.
`admin-signin-ticket/handler_test.ts` (11 deno tests): only POST; size and JSON limits; bad address refused before Cloudflare is asked; no ticket without a passed check (missing, wrong type, too long, failed, Cloudflare error); same answer for any address; 429 on the limit; 500 hides the reason; Turnstile only passes on an explicit success; hosted project without a secret is closed.
`apps/admin/src/lib/signinTicket.test.ts` (8 tests): setting is off unless exactly `on`; status mapping, unknown statuses are errors; request carries only the address and token; network failure is an error; messages reveal nothing; in ticket mode Turnstile is not checked a second time and the ticket is asked for BEFORE the password is sent; no service-role key in the portal.

## 5. Authentication regression suite (run before AND after every step of the rollout)
Automated (already green): the pgTAP matrix above, `admin_second_factor`, `admin_step_up`, `admin_session_*`, `tenant_isolation`, `security_hardening`; `node --test scripts/admin-session-rule.test.mjs` (2-day rule, no idle logout); the portal tests; deno tests for `admin-2fa`, `admin-password-reset`, `admin-signin-ticket`.
Manual drill on a PROJECT WITH THE HOOK ENABLED (TEST project only, fake accounts; the owner or I with the owner's yes): each row must behave as written.
| # | Action | Expected |
| --- | --- | --- |
| 1 | Admin signs in through the portal (Turnstile solved), then enters the emailed code | works; dashboard opens |
| 2 | Same admin, direct call to `/auth/v1/token?grant_type=password` with the right password and NO ticket | 403 "Sign in through the admin portal..." (visible in the Supabase Auth logs; no audit row, section 7) |
| 3 | Same, but twice in a row after one portal sign-in | the second direct call is refused (ticket used up) |
| 4 | A direct call 70 seconds after a portal ticket | refused (expired) |
| 5 | Worker signs in with the phone code | works, unchanged |
| 6 | Customer signs in with the phone code (the customer app is Shariq's; test with a fake resident through the API) | works, unchanged |
| 7 | A signed-in admin keeps the app open past one hour (token refresh) | stays signed in |
| 8 | Admin "Forgot password" end to end | works (recovery is not checked) |
| 9 | Admin signs out on one device, signs in on another | works |
| 10 | Wrong password through the portal | the same generic error as today |
| 11 | Turnstile not solved | "Complete the security check and try again."; no ticket written |
| 12 | Set `ADMIN_SIGNIN_TICKETS` empty again | portal behaves as before; hook still refuses direct calls until it is switched off in the dashboard |
| 13 | Switch the hook off in the dashboard | direct admin password sign-in works again (old state); workers and customers never affected |
Any failure in rows 1, 5, 6, 7 or 8 stops the rollout.

## 6. Rollout order (each step needs the owner's yes; steps 1 to 3 are reversible)
1. (done) Migration 0129 on TEST, tests green.
2. Owner says yes: apply 0129 to DEV (inert: the hook is not enabled). Check that nothing changed.
3. Owner says yes: deploy `admin-signin-ticket` to DEV; secret `TURNSTILE_SECRET_KEY` is already set for `admin-password-reset` (Supabase secrets are per project, shared by functions). Call it once with a bad token (expect 403).
4. Owner says yes: on the TEST project enable the hook (dashboard: Authentication, Hooks, Custom Access Token, `public.custom_access_token_hook`) and run the drill in section 5 against TEST with fake users.
5. Owner says yes: set `ADMIN_SIGNIN_TICKETS=on` in Vercel (portal) FIRST, then enable the hook on DEV. Order matters: with the hook on and the setting off, nobody can sign in to the portal. Run drill rows 1 to 13 on DEV.
6. Production (not created yet): repeat on the production project before it opens.
**Rollback at any step:** switch the hook off in the dashboard (instant; admins sign in as before even with the setting still on, because tickets are then merely unused); set the portal setting empty. Nothing needs a migration to undo.
**Never enable the hook before the portal setting is on**, and never enable it on the shared DEV project while Shariq or workers are testing without telling them (it runs for every token, but only refuses admin password sign-ins).

## 7. Open risks to watch
- The hook runs for every token of every app: it is fast (a single indexed select) but if it ever times out Supabase refuses the sign-in. Watch auth logs after step 5.
- `custom_access_token_hook` must stay `security definer` with an empty `search_path`; the pgTAP file checks the grants.
- The Password Verification Attempt hook (a cleaner fit) is Teams/Enterprise only. If the plan changes, this design can move to it without changing the portal or the function.
- Ticket allowance: 20 tickets an hour per address (unused ones count). Someone who solves Turnstile 20 times for an admin's address in an hour could make the real admin wait for the next hour ("Too many sign-in attempts"). That costs 20 human solves, far more than today's 10 wrong tries, and it is visible in the audit log (a ticket row per attempt). Lower or raise the number in `admin_signin_ticket_issue` if it proves wrong; do not remove it.

## 8. Findings from the TEST drill (19 Dec 2026, `scripts/challenge-signin-ticket-hosted.cjs`, hook enabled on the TEST project)
- **Result: 15 of 15 sign-in checks pass** against Supabase's real auth address: admin without a ticket 403; with a ticket 200; the same ticket twice refused; another address's ticket and an expired ticket refused; worker and resident password sign-ins unchanged and use up nothing; admin token refresh, recovery link and magic link unchanged; a ticket sign-in still needs the emailed code.
- **Bug found by the drill, fixed by migration 0130:** a project rebuilt from migrations (TEST after a reset) did not give `supabase_auth_admin` USAGE on schema public, so with the hook on EVERY sign-in, including workers, failed with 500 "Error running hook". The dashboard's "Create hook" button grants it, a reset removes it. 0130 grants it explicitly. DEV already had it (checked, read-only). Lesson: after any reset or rebuild of a project that has the hook, run the drill again.
- **Audit row not kept (correction of an earlier claim):** Supabase Auth rolls back the hook's database writes when the hook refuses a sign-in, so `admin_signin_refused_no_ticket` is never saved in a real refusal. Use the Supabase Auth logs (403 on `/token`) for monitoring. A future migration can drop the unused insert.
- Not covered by the script (manual, on DEV): the real Turnstile path through the portal (rows 1, 9, 10, 11 of section 5), sign-out and sign-in on another device, and the rollback rows 12 and 13.
