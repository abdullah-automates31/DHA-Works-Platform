# Admin sign-in: CAPTCHA and emailed-code limits (investigation, 17 Dec 2026)

**Update 19 Dec 2026 (owner decisions):** D APPROVED and built (0128, live). B REJECTED (keep the 10-attempt limit). A APPROVED IN PRINCIPLE and built as 0129 and 0130 with the plan docs/ADMIN-SIGNIN-TICKET-PLAN.md; tested on TEST (hook enabled there), OFF on DEV. C not done. The text below is the original investigation (17 Dec) and still describes the risk.

Status: **investigation and proposal only. Nothing in the database, the Edge Functions or Supabase settings was changed.**
Owner's rules for this task: no project-wide Supabase CAPTCHA (it would also block the worker and customer apps), and a
Turnstile check in the browser alone is not enough protection. No migration, deploy or production change without the owner's yes.

## 1. What happens today (read from the code)

1. Password step. The portal checks Cloudflare Turnstile **on its own server** (`apps/admin/src/lib/turnstile.ts`, called from
   `signin/actions.ts`) and then calls `supabase.auth.signInWithPassword`. The check lives in the portal, not in Supabase.
2. Anyone who calls Supabase's auth address directly (`/auth/v1/token?grant_type=password`, the anon key is public) never meets
   Turnstile. Supabase's own per-address rate limit still applies; the password must still be right.
3. A password-only session opens nothing: `is_admin()` also needs a verified session (emailed code, valid 2 days).
4. Emailed code (`admin-2fa` function, `admin_issue_challenge`, `admin_verify_code`):
   - a code is tied to the session that asked for it (a different session cannot try it);
   - 10 minutes, one use, 5 wrong tries per code;
   - new code: 1 a minute and **5 an hour per account**;
   - **all wrong tries of one account in the last hour are added up; at 10 every session of that account is told "locked"**.

## 2. The risk, stated exactly

It needs the **password** first. With it, someone can use only Supabase's address (no Turnstile):

| Step | Effect |
| --- | --- |
| sign in, ask for a code (2 times) | 2 emails reach the real admin |
| 5 wrong tries on each code | 10 wrong tries in the hour |
| result | the real admin's own code is refused as "locked" for the rest of the hour; repeatable every hour |

Also: 5 code requests an hour use up the issue limit, so the real admin cannot ask for a code ("too many codes").
The attacker learns nothing and gets no access. This is a **lock-out (availability) risk, not a way in**.
Guessing the code itself stays hard: at most 5 codes an hour x 5 tries = 25 guesses an hour out of 1,000,000.

## 3. Why Turnstile alone cannot be the answer

- Turnstile tells a script from a person. A person who holds the password can pass it.
- Checked only in the portal it protects the portal's form, not Supabase's address. The only way to make it count is to make
  **Supabase's own sign-in refuse** a password attempt that did not come through a Turnstile check.

## 4. Options (nothing is built)

### A. Server-enforced gate on the password step (the real fix for the bypass)
- Supabase has no CAPTCHA switch per account, and the Password Verification hook needs the **Teams or Enterprise plan**
  ([Supabase docs](https://supabase.com/docs/guides/auth/auth-hooks/password-verification-hook)).
- What works on Free and Pro: the **Custom Access Token hook** (a Postgres function, runs whenever a token is made) can return an
  error, and its input says how the user signed in (`password`, `token_refresh`, `otp`, ...)
  ([docs](https://supabase.com/docs/guides/auth/auth-hooks/custom-access-token-hook)).
- Design: a new small public Edge Function checks Turnstile with Cloudflare and writes a **one-time sign-in ticket** (email, 60 seconds).
  The portal calls it instead of checking Turnstile itself. The hook, **only for `password` sign-ins of admin accounts**, refuses
  unless a live ticket exists and uses it up. Workers, customers, refresh and recovery sign-ins are untouched.
- Result: a direct call to Supabase with a stolen password fails without a ticket, and a ticket costs one Turnstile solve.
- Cost and risk: 1 migration (ticket table, hook function, grants), 1 new function, the hook switched on in the Supabase dashboard.
  The hook runs for **every** sign-in of **every** app, so a mistake could stop worker sign-ins. It needs its own pgTAP, a drill on the
  TEST project with a worker and a customer account, and a rollback step (switch the hook off in the dashboard).

### B. Stop one account's wrong tries from locking another session (small database change)
- Today's shared "10 tries an hour" is the only thing that lets an attacker's session lock the real admin's session.
- The per-code limit (5) together with the 5-codes-an-hour limit already holds guessing to 25 an hour, so the shared sum can go
  or be raised to 25 without raising the real risk much (2.5 times the guess budget; still about 0.003% an hour).
- Does not fix the "5 codes an hour used up" case. Option: keep one of the 5 hourly code slots only for a session that has not asked yet.
- Cost: 1 migration changing `admin_verify_code` (and maybe `admin_issue_challenge`), pgTAP, TEST proof. **Needs a decision:**
  security margin against lock-out.

### C. Turnstile again at the code step
- The same one-time token cannot be reused, so the code page would need a second widget (extra step for every sign-in).
- Stops scripted floods of the emailed code only. Not recommended before A; weak value for the extra click.

### D. Notice it quickly (no migration)
- The audit log already records `admin_code_wrong` and `admin_code_locked`. The Settings audit log filter and a dashboard line
  "wrong sign-in codes in the last hour" would make an attack visible within minutes. Small portal-only change.

### E. Settings to check in the Supabase dashboard (not read by me; hosted values unknown)
- Auth, Rate Limits: sign-ins per 5 minutes per address (local file says 10), email per hour.
- Password rules: portal already requires 12 or more characters on change.
- A Vercel firewall rule on `/signin` exists (30 a minute per address) but does not cover Supabase's own address.

## 5. Recommendation

1. **D now** (portal only, no risk), if the owner wants it.
2. **B** to remove the lock-out, with the owner accepting 25 instead of 10 guesses an hour.
3. **A** as the proper answer to the bypass, built and drilled on TEST first, deployed only on the owner's word.
4. Not C.

Decision for the owner: A and/or B, and whether D is wanted. Until then the risk stays as in section 2 (needs the password; lock-out of up to one hour at a time; no way in).
