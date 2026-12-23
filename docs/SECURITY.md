# Security

Version 2.0 (draft), 27 Oct 2026 (updated for the competing-quotes model); worker auth updated 30 Oct 2026. Companion to [PRD.md](PRD.md). Items marked **Pending** need a decision from Shariq Bhai.

## 1. Principles

- **Least privilege:** every user and every app reaches only the data its role needs.
- **The database enforces the rules:** access is controlled by Postgres Row Level Security (RLS), not only app code. A modified app must not be able to read or change other people's data.
- **Collect only what we need:** CNIC and address proof are sensitive. Keep them private, restrict who sees them, delete them on a schedule.
- **Log everything important:** verification decisions, suspensions, complaint outcomes, admin actions.

## 2. What we protect

| Data | Sensitivity | Who may see it |
| --- | --- | --- |
| CNIC number and photos (workers and residents) | High | Owner and DHA admin only |
| Utility bill, police certificate | High | Owner and DHA admin only |
| Phone, email, date of birth, gender | Medium | Owner and admin. A worker's phone is also their sign-in identifier but is never shown to residents before acceptance. **A resident's phone number and a worker's phone number are shown to the other party only after the resident accepts that worker's quote.** |
| Home address (phase, lane, plot, floor) | Medium | Owner and admin. Workers see phase and lane on the job post; **plot and floor only after acceptance** (confirmed by Shariq, 26 Oct). |
| Job text, job photos, job voice note | Medium | The resident, workers whose category and phase match (while the job is open), the accepted worker and admin |
| Quotes | Medium | The resident, the worker who wrote it, admin. Competing workers never see each other's quotes. |
| Worker voice introduction, profile picture | Low | Residents viewing the worker |
| Individual reviews | Medium | The resident who wrote it and admin. **Workers never see who rated them or the individual reviews**; they see only their own average. |

## 3. Authentication

- Supabase Auth. The worker app uses **phone number + WhatsApp OTP** (six digits); email sign-in has been removed from that app. Resident and admin apps are not built; their planned sign-in remains email/Google. See [DECISIONS.md](DECISIONS.md).
- The worker's phone number is also their sign-in identifier. It is still private profile data: other users see it only under the contact-release rule. It is never exposed in a job feed or notification.
- **Production WhatsApp is not configured.** It needs Twilio or Twilio Verify with a WhatsApp sender/Messaging Service and the token stored server-side as `SUPABASE_AUTH_SMS_TWILIO_AUTH_TOKEN`. An ordinary SMS gateway is not a WhatsApp substitute. Local fixed test OTPs must never be enabled on hosted DEV or production: they live only in the generated `.supabase-local/` config (git-ignored), never in `supabase/config.toml`, which is what `supabase config push` sends. `npm run safety:supabase` (also run by `npm run db:local` and `npm run supabase:config-push`; the git pre-push hook checks the config in every commit being pushed) fails on any static test OTP, literal or placeholder Twilio credential. Hosted config is pushed only with `npm run supabase:config-push -- <target>`, which also checks the linked project ref against `scripts/supabase-targets.json`, blocks the Relay and `dha-suite` refs, pins the CLI version and, for production, requires real Twilio credentials in the environment. A raw `supabase config push` bypasses these checks and, because the shared config has Twilio disabled, could switch Twilio off on a hosted project, so it is never run against hosted projects.
- Resident and worker accounts are separate. One sign-in identifier maps to one role; a person using both roles needs two accounts.
- Admin portal: email and password with mandatory two-factor authentication. Admin accounts are created by an existing admin only.
- Rate limits on login and OTP requests; lockout after repeated failures.
- Short-lived tokens with refresh. Apps store tokens in secure device storage.

> Note: the Security draft described phone number as the main identity, while the PRD said email and Google first. The worker app now uses phone + WhatsApp; resident/admin identity is still to be built.

## 4. Authorization (roles and RLS)

Roles: **customer**, **worker**, **admin**. The role is stored on the server and checked in every RLS policy; it is never trusted from the app.

| Object | Customer | Worker | Admin |
| --- | --- | --- | --- |
| Own profile | Read, update (not role or status) | Read, update (not role or status) | Read, set verification and account status |
| Jobs | Create, read, cancel own | Read open jobs in their category and phase while approved and active; read jobs they have interest in or won | Read all, cancel |
| Job private details (plot, floor, phone) | Own | Only the accepted worker | Read all |
| Quotes | Read quotes on own jobs; accept or reject | Create and withdraw own quotes; read own only | Read all |
| Reports | Create for own jobs in the allowed window; read own | Same | Read all, record outcomes |
| Reviews | Create once per cash-collected job | **No access** (aggregate rating only) | Read all, hide if abusive |
| Audit log | None | None | Read only; nobody can edit or delete |

**Accept safety.** Accepting a quote is one atomic transaction on a locked job row, allowed only for the owning resident while the job is open, interested or quoted. Interest and quotes are allowed only for Approved, non-suspended workers who match the job's category and phase.

**Privileged actions** (approve a worker or resident, suspend, resolve a report, cancel a job) run only in server-side functions that check the admin role and write to the audit log. The service-role key never ships in either mobile app or the browser.

## 5. Document and image storage

- Supabase Storage with **private buckets** (`identity`, `job-media`, `worker-media`, `report-media`). No public URLs.
- Short-lived signed URLs. Storage policies mirror the table rules: the owner uploads, the owner and admin read.
- Limits on file type (JPEG, PNG, and short audio clips for voice notes and introductions) and size; compress on the phone because the free tier has about 1 GB. Strip EXIF location metadata on upload.
- **Pending:** retention. Suggested: delete CNIC and bill images some time after account closure; keep the verification decision and audit entry.

## 6. Data protection

- HTTPS only. Supabase encrypts data at rest.
- Secrets (database URL, service key, Expo and Vercel tokens, Twilio/WhatsApp provider token) live in the host's environment settings, never in the repository. Commit `.env.example` files without real values.
- Separate Supabase projects for development and production with different keys.
- Backups: the free tier has no point-in-time recovery, so we run our own scheduled backups: a daily `pg_dump` of the database (run from CI or a small scheduled job using a read-only connection string kept as a secret), plus a copy of the Storage buckets (a database dump does not include uploaded files), stored encrypted outside Supabase with limited access, a retention rule for old backups, and a restore test before any real data is held. Backups contain CNIC and bill images, so they get the same protection as the live data (encrypted, access limited to the owner and named staff).
- Logs must not contain CNIC numbers, phone numbers or free-text report content.
- A person can ask for their data to be deleted. Admin follows a written procedure (what is removed, what is kept for the audit trail).

## 7. Abuse and trust controls

- **Contact details hidden until acceptance.** There is no chat in MVP 1. Phone and plot number are released only after a quote is accepted, which reduces side deals before the platform records a choice.
- **Fake accounts.** Workers must be approved (CNIC, police certificate or references, photo) before quoting. Residents must be approved (CNIC and a recent bill matching the address) before posting. Both are manual staff decisions.
- **Fake or retaliatory reviews.** Only the resident of a cash-collected job, one review per job, anonymous to the worker; admin hiding is logged.
- **Spam jobs and quotes.** Built: open jobs expire after 24 hours, a worker has at most 5 unanswered quotes (0147), reports are limited per job and per day (0125), uploads per 30 days (0124). Limits for posting are decided before launch.
- **Reports.** From Scheduled until 7 days after completion (a staff setting). "I feel unsafe" in the worker app files a report that comes first in the staff list with both phone numbers; in the customer app it does so with pull request #35 (section 34). Outcomes: no action, warning, suspend, with a reason, logged. Staff can cancel a job as a separate audited action.
- **Physical visit safety.** CNIC and police certificate (or references), ratings, the Verified badge, the helpline 1092 and the unsafe-report path are a screening and response step, not a guarantee.

## 8. Hardening

- Apps contain only the public Supabase URL and the anon (publishable) key. All protection comes from RLS.
- Validate every input on the server as well as in the app, using shared types.
- Admin portal: Content Security Policy headers, secure cookies, CSRF protection, no secrets in browser code, role checks on every page and API route.
- Release builds only through EAS Build with signed keys kept by the owner. Back the keystore up in two places.
- Run `pnpm audit` in the pipeline and review updates regularly.

## 9. Audit log

Append-only: who, what, when, which record, old and new value, reason. Covers worker and resident decisions, suspensions, report outcomes, job cancellations by staff, stuck-job actions, review hiding and admin sign-ins. Nobody, including admin, can edit or delete rows.

## 10. Security testing

- **6 Nov audit of the worker app and backend (fixed in migration 0032, tests in `supabase/tests/security_hardening.test.sql`):** upload gate and per-user file caps on every bucket, `worker-media` visible only to the owner, staff and a resident with a quote from that worker, limits on free text and amounts, https-only server URL in release builds and Android backup off. Checked and found sound: RLS on every table, no `anon` privileges, `search_path` pinned on every security-definer function, workers cannot change role, rating, notifications or cash, resident phone and plot reach only the accepted worker, CNIC bucket not readable by its owner, no secrets in git. Still open: see OPEN-QUESTIONS #9, #10 and #12.

- **RLS tests (pgTAP):** per table, prove a customer, a worker and an unrelated user cannot read or write what they should not. The most important test set.
- **Accept race test:** concurrent accepts on one job give exactly one winner; the other quotes become not selected.
- **Supabase advisors:** run the security advisor before each release; fix every warning.
- **Manual abuse checks:** read another user's CNIC link, guess job IDs, post a job in another phase, request a phone number or plot number before acceptance, read a competitor's quote or a review as a worker.

## 11. Incident response (simple version)

1. Detect: user report, unusual log spike, or Supabase alert.
2. Contain: disable the affected account or feature, rotate the exposed key.
3. Review the audit log and storage access to see what was exposed.
4. Tell the affected people and DHA staff.
5. Fix the cause and add a test so it cannot return.

## 12. Pending decisions

| # | Decision | Suggested default |
| --- | --- | --- |
| 1 | Production WhatsApp OTP provider and cost | Twilio or Twilio Verify with a WhatsApp sender; account, sender and cost still to configure. Local test OTPs are not a production substitute. |
| 2 | Retention of CNIC and bill images | Delete after account closure plus a fixed period |
| 3 | ~~Address visibility to workers~~ | **Decided:** area before acceptance; phone, plot and floor after (Shariq, 26 Oct) |
| 4 | ~~Who reviews resident onboarding~~ | **Decided:** DHA staff review CNIC and bill by hand |
| 5 | ~~Extra worker checks~~ | **Decided:** police certificate or 2 references, in the MVP |
| 6 | ~~Backup level~~ | **Decided (27 Oct):** we create our own backups (daily dump plus storage copy, encrypted, restore-tested) |
| 7 | Legal: privacy notice and terms | Short privacy policy and terms at sign-up; get them reviewed |

## 13. Authentication and authorization bypass review (6 Nov 2026, 15 classes)

Each class was checked against the real code and hosted DEV, not assumed. Migration 0033 and `config.toml` changed only where there was a gap.

| # | Class | Result | Where |
| --- | --- | --- | --- |
| 1 | SQL injection | **Already safe.** The apps call SQL functions with typed parameters. No function builds SQL from user text: the only `format()` (in `submit_review`) builds a notification sentence, not a query. No `EXECUTE` on user input. | `supabase/migrations`, checked on DEV |
| 2 | Parameter pollution / tampering | **Already safe.** Signed-in users have SELECT only, plus write on three admin-only catalogue tables guarded by `is_admin()` policies. Role, status, ratings and links change only inside security-definer functions. | 0006, 0015, probed on DEV |
| 3 | Response manipulation | **Already safe.** Nothing is trusted from the client. Every function takes the caller from `auth.uid()` through `private.me(role)` (role, approved, not suspended) and RLS checks the same on reads. The two helpers without a caller check (`get_setting`, `is_filed_bill`) return no private data. | 0007 to 0009 |
| 4 | JSON injection | **Fixed.** `set_my_references` was the only function taking `jsonb`; it accepted any shape. Now: a list of at most 5 objects, only the keys name / phone / address, strings within their length, otherwise one clean refusal. | 0033, `auth_hardening.test.sql` |
| 5 | Session fixation | **Already safe.** GoTrue issues a new session on each OTP verification. The app wipes cached private photos on `SIGNED_OUT` and stores nothing before sign-in. | `lib/auth.tsx` |
| 6 | JWT / algorithm flaws | **Already safe.** PostgREST verifies tokens; the app holds only the anon key. The one Edge Function (`send-push`, deployed on DEV, version 9 on 17 Nov) takes no user JWT: it is gated by a shared secret in a header, compared in constant time, and refuses to run if the secret is unset (23 Deno tests). So there is no custom JWT code to get wrong. | `send-push/handler.ts` |
| 7 | IDOR | **Already safe.** UUID keys plus RLS on every table: a user reads only their own rows, a worker only jobs that match them or that they hold. Probed on DEV as a worker, as a user with no profile and as anon. | 0006, 0025, 0032 |
| 8 | Token extraction | **Already safe.** The session lives in `expo-secure-store` (Android Keystore-encrypted), chunked for its size limit, passed to `createClient` as the storage engine; Android backup is off (0032). A rooted phone can still read a live session, as on any app. | `lib/secureStorage.ts`, `supabase.ts` |
| 9, 10 | Credential stuffing, OTP request flooding | **Tightened (config).** Per IP: sign-ins 10 per 5 min, verifications 10 per 5 min, one SMS per number per 60 s (was 30 / 30 / 5 s). The 30 SMS per hour limit is project-wide, so a flood can use it up and block real logins until CAPTCHA or Twilio Fraud Guard is on. | `supabase/config.toml` (local); **on hosted DEV set the same values by hand in the dashboard (Authentication > Rate Limits and Providers > Phone), not with `supabase:config-push`: config.toml has the Twilio provider disabled and no test numbers, so a push could switch off phone sign-in and the dashboard test OTPs** |
| 11 | Phone enumeration | **Already safe.** `signInWithOtp` with create-user returns the same result whether or not the number exists. The wrong-code message is one message for wrong, expired and unknown. A duplicate CNIC says only "unavailable". | `features/auth/*`, `profile/errors.ts` |
| 12 | OAuth / social login | **Not in use.** The worker app has only phone OTP. For the future admin and customer apps: enable only the providers needed, set the client id, keep `skip_nonce_check = false`, add exact redirect URLs, and never trust the provider's email unless `email_verified`. Supabase verifies the provider's signed token itself. | blueprint only |
| 13 | OTP brute force | **Mitigated, not solved.** GoTrue cannot cancel one code after N wrong tries. Compensating limits: 10 verifications per 5 min per IP, a short code life (set the SMS OTP expiry to 60 s in the dashboard), CAPTCHA on request. The real fix is Twilio Verify (5 tries per code, then it is cancelled, plus Fraud Guard): `[auth.sms.twilio_verify]`. Needs the Twilio account (OPEN-QUESTIONS #5, #12). | config and Twilio |
| 14 | Number change / identity reset | **Not offered.** The contact phone of a phone account is the number that signed in and the client value is ignored. The app has no way to change the sign-in number (Shariq, 6 Nov), and migration 0034 (trigger `lock_login_phone` on `auth.users`) refuses any change of a phone that is already set and any pending change, so a direct API call fails too. Setting a phone for the first time (null to a number) is still allowed. Moving an account to a new number is a staff/database action (disable the trigger for that statement). | 0033 |
| 15 | Registration races | **Fixed.** `register_profile` serialises one user's requests with an advisory lock and turns any unique violation into "profile already exists" or the original key error. Phone and CNIC are unique at the engine. Two sessions racing for one user or one CNIC give exactly one profile (`concurrency/register_race.sh`). | 0033 |

Before real users: on hosted DEV set sign-ins and verifications to 10 per 5 min, one SMS per number per 60 s, and the SMS OTP expiry to 200 s in the dashboard (the DEV expiry is 500 s today); for production use `npm run supabase:config-push -- production` only once the real Twilio values are in place, switch to Twilio Verify, and remove the fixed DEV test OTPs (OPEN-QUESTIONS #12).

## 15. Sign-in and takeover hardening (7 Nov 2026, migration 0036)

Sign-in is a phone number and a one-time code. These controls limit what a SIM swap, a recycled number or code guessing can do. Each was attacked on purpose (`scripts/challenge-auth-local.mjs`, `scripts/challenge-guess-hosted.mjs`).

| Risk | Control | Status |
|---|---|---|
| Code guessing | Config: 10 sign-ins and 10 verifications per 5 min per IP, 1 code per number per 60 s. **Local test:** the per-number 60 s limit works. The local auth server does not enforce per-IP limits at all (no rate-limit IP header), so they cannot be proven locally. **Hosted DEV drill (7 Nov): first FAIL** (30 wrong codes per 5 min, the Supabase default), because `config.toml` is never pushed to DEV. After the user set token verifications and sign-ins to 10 by hand in the dashboard, the drill printed **PASS** (cut off after 8 wrong codes). Re-run `HOSTED_ANON_KEY=... node scripts/challenge-guess-hosted.mjs` after any dashboard change. | **Fixed on DEV (7 Nov), by hand** |
| Long code life | SMS OTP expiry 200 s (user decision 7 Nov; 60 s is stricter but tight on slow networks; DEV was 500 s). Dashboard only. | **Open on DEV** |
| Fixed test OTPs | They exist on hosted DEV by design for Shariq's testing; the tracked config can never hold them (guard). `npm run safety:prod-ready` fails while a test OTP, default rate limit, missing CAPTCHA, missing Twilio Verify or missing session limit would reach production. | **Open until production (OPEN-QUESTIONS #12)** |
| No CAPTCHA, no 5-tries-per-code | Needs the Twilio account (Verify + Fraud Guard) and hCaptcha/Turnstile. `safety:prod-ready` reports them as blockers. | **Open, needs Twilio** |
| Silent takeover | Migration 0036: every sign-in after the first creates a `new_sign_in` notification (no data in it; shown in the app and sent as a push now that `send-push` is deployed). A failing notice never blocks a sign-in. | Built, tested |
| Attacker keeps access | The "Sign out other devices" button was removed from the worker app on 17 Nov (owner decision); the customer app never had it. | Removed by owner |
| Suspended worker keeps a session | 0036 trigger ends every session and removes the push tokens at the moment of suspension (on top of every RPC refusing a suspended account). Verified end to end. | Built, tested |
| Sensitive actions after a takeover | Not built: no fresh-code check before cash entry or other sensitive steps. Recommended before launch. | **Open (design decision)** |
| `send-push` | Reviewed: POST only, shared secret compared in constant time, fails closed with no secret, recipients only from the database, no phone, plot or amount in any push (tested), tokens of suspended accounts skipped. Deployed on DEV (version 9, 17 Nov); a production deploy needs its own secret, scheduler and the user's go-ahead. | Reviewed, 24 Deno tests |

## 16. Admin portal sign-in (7 Nov 2026, migrations 0037 to 0039, docs/ADMIN-PORTAL.md)

Staff sign in with email + password (plus a Turnstile check) and then a six-digit code **emailed** by the `admin-2fa` Edge Function (migration 0055, 15 Nov; the authenticator app of 0052 was replaced at the owner's request, and its functions stay in the database unused). Every control was attacked directly against the API, bypassing the screens (`scripts/challenge-admin-session-local.cjs`, 46 checks for the emailed-code flow, 18 Nov; it replaced the old authenticator drill; the busy-worker drill `scripts/challenge-busy-worker-local.cjs` is current), and the screens were driven in a real browser.

| Risk | Control | Status |
|---|---|---|
| Stolen admin password | `is_admin()` also needs this session verified (`admin_verified_sessions`, 4 hours since migration 0046, deleted with the session). Password-only sessions are refused by every admin RPC, read no other profile, no audit log and no identity document; they cannot mark themselves verified. | Built, tested (pgTAP 67 + 84 assertions, live drill) |
| Guessing the code | 5 wrong tries lock that code (a refused call returns a status instead of raising, so the count is kept); even the real code is refused once locked; 10 minute life; 1 code per minute and 5 per hour per account; a code works only for the session it was issued to and only once. | Built, tested |
| Code leaks | Only a salted hash is stored; the code is never returned by the function, never written to the audit log, never in a URL. The function reads the user and session from the verified JWT and mails only that account's own address; the body cannot name anyone. | Built, tested (Deno 11 tests) |
| Becoming an admin | No code path creates an admin except `accept_staff_invite`: needs an invite made by a verified admin, the one-time token (hash stored, 7 days, one use) AND a session for that same email. Invalid cases all give one message. `register_profile` still refuses `admin`. | Built, tested |
| Identity data access | Opening an applicant is audited (`verification_viewed`); the queue never returns a CNIC, the detail only a masked one; documents open by signed URLs of 5 minutes; storage paths are validated; decisions need every checklist item (approve) or a reason (others) and are audited with a notification. | Built, tested |
| Abuse of suspend | Cannot suspend yourself or another admin; reason required; ends sessions and push tokens (0036) and flags the worker's live jobs for staff. | Built, tested |
| Web layer | No service-role key in the app; server actions re-validate everything; proxy refreshes cookies and redirects the signed out; CSP, no framing, no referrer, no-store, nosniff, HSTS. | Built. CSP still allows inline scripts (OPEN-QUESTIONS, admin portal item 4). |
| Hardening 10 Nov (migration 0046, not yet on DEV) | Verified session 4 hours (was 12). Wrong code guesses are capped per ACCOUNT (10 an hour across all codes, each one audited as `admin_code_wrong`). The invitation page checks the one-time token (`check_staff_invite`) before it creates any account. CSP uses a per-request nonce with `strict-dynamic`: no `'unsafe-inline'` for scripts, `base-uri 'none'`, `upgrade-insecure-requests`. Session cookies are HttpOnly, SameSite=Lax, Secure in production (`lib/cookies.ts`). Extra headers: CORP same-origin, HSTS preload, no source maps. | Built, tested (pgTAP `admin_hardening` 14, unit 55, live check of nonces) |
| Weaker second factor | **Reversed 15 Nov (migration 0055, owner decision):** the emailed code is the second factor again for sign-in and step-up (it was replaced by authenticator-app codes on 14 Nov, 0052). The weakness returns: anyone who can read the admin's mailbox and knows the password gets in. Limits that stay: code valid 10 minutes, 5 tries, one a minute, 5 an hour, lock after 10 wrong tries in an hour, all in the database. Switching back to the authenticator app needs a portal change (the 0052 functions are still there). | Built, pgTAP (`admin_second_factor`, `admin_step_up`), browser-tested locally only |
| A reporter reads the staff decision on their own report | Table-wide SELECT on `reports` was revoked from app users (0053); only the columns that are theirs are granted, and `my_reports()` returns a plain status and "action taken / no action". Report notices carry only the case code and that outcome. | Built, pgTAP (`report_tracking`) |
| Mail delivery | `admin-2fa` needs a mail provider and secrets; not deployed. | **Open** |

## 17. Admin portal operations (8 Nov 2026, migrations 0041 and 0042)

Every new admin function starts with `is_admin()` (a verified, second-factor session) and raises the same "not available" error for everyone else. pgTAP `admin_operations.test.sql` calls all 32 functions as a password-only admin, a resident and a worker and checks anon has no execute right; it also checks that the staff-only tables (`helpline_calls`, `staff_notes`) cannot be read directly.

| Risk | Control |
|---|---|
| Staff act without a trace | Every action writes `audit_log` with the staff member and reason in the same transaction: report decisions, calls and notes, job cancel / resume / replace, cancellation decisions, review hide / show, settings, categories, phases, staff removal, messages, helpline calls. Opening a case, a person or an applicant is audited too. |
| Identity data | Lists never return a CNIC; person pages return it masked. Documents open by 5-minute signed URL. Phone numbers appear only on the case, job and person pages (for call-back). |
| Cancelling paid work | A job in cash collected or reviewed can never be cancelled; unpaid jobs need a written reason; both people are told. |
| Locking everyone out | The last active category, the last active phase and the last active admin cannot be switched off or removed; nobody removes themselves. |
| Review manipulation | Reviews are hidden, never deleted, with a reason; the average is recomputed by a trigger so a new rating cannot undo a hide. |
| Invite abuse | /accept-invite is public but only works with the one-time token (hash stored, 7 days); every failure shows the same sentence. The invite list never shows tokens. The invite link is shown once. |
| Search and paging | One escaped, length-capped search helper; pages are capped at 50 rows. |

## 18. Admin portal and worker app hardening (11 Nov 2026, migration 0048, docs/TEST-PLAN.md section 7)

Added after a code-level review of both apps. Everything below is built and tested locally; the hosted pieces (Vercel, Turnstile keys, the dashboard settings) are listed at the end as things the owner must do.

| Risk | Control | Status |
|---|---|---|
| A stolen but verified admin session does the most damaging actions | **Changed: the step-up code is off since 18 Nov (0060); a session ends after 2 days since 6 Dec (0110).** As built first: **Step-up:** invite or remove staff, suspend or reactivate, cancel or replace on a job, decide a cancellation, settings, categories and phases need a code typed in the last 15 minutes (`admin_verified_sessions.fresh_at`, `private.admin_fresh()`). The database raises `confirm with a new code`; the portal sends the person to `/confirm`, then back to the page they were on (the return path is a same-site path only, `lib/stepup.ts`). Every confirmation is audited as `admin_step_up`. The same limits apply to codes (1 a minute, 5 an hour, 10 wrong guesses an hour). | Built, pgTAP `admin_step_up` (37), unit tests, live browser run. **Switched off 18 Nov 2026 (owner, migration 0060):** `admin_fresh()` now accepts any verified session, so the code is asked only at sign-in. **0061 (audit, 18 Nov):** the unused 0052 authenticator functions are closed; sign-in still lasts until sign-out (owner); live drill `scripts/challenge-admin-session-local.cjs` (28/28 refused, including stolen tokens after sign-out). Residual risk: a stolen cookie works until the staff member signs out. **5 Dec 2026:** a 12-hour limit (0095) was tried and removed (0097) on the owner's order: sign-in lasts until sign-out; the accepted risk is listed in section 21. |
| The same stolen session approves fake workers or hides reviews | **Step-up extended (migration 0049):** deciding a verification, deciding a report case, hiding or showing a review, resuming a job and sending a message to a user also need a fresh code. Notes, call logs and read-only screens do not. | Built, pgTAP (`admin_step_up`), browser-tested |
| Invite token in logs | **Invite link (14 Nov):** the one-time token now sits after the `#` of the link, which a browser never sends to the server. The page reads it, then removes it from the address bar; older `?token=` links still work until they expire. | Built, unit tested, browser-tested |
| A visitor invents the address Turnstile sees | `lib/turnstile.ts clientIp()` trusts only `x-vercel-forwarded-for` and `x-real-ip` (set by the platform) and only a real-looking IP; the first `x-forwarded-for` entry is ignored. | Built, unit tested |
| A stuck call holds a page open | Every Supabase call from the portal (database, auth, storage) stops after 15 seconds (10 in the proxy): `lib/timeout-fetch.ts`. | Built, unit tested |
| Reloads fill the audit log | The user, verification and report detail screens record a view once per person, record and 10 minutes (migration 0050). | Built, pgTAP (`admin_view_audit_and_search`) |
| An abandoned screen stays signed in | **Idle logout is OFF since 14 Nov (`IDLE_LIMIT_MS = Infinity`); it is only a cookie convenience a thief also holds. A sign-in ends after 2 days and needs a new emailed code (owner, 6 Dec 2026, migration 0110; it replaced "until sign-out").** Built earlier: 30 minutes without a request signed the staff member out (HttpOnly `dha_active` cookie in `src/proxy.ts`, pure rules in `lib/idle.ts`). Supabase's own session timebox needs a paid plan. | Built, unit tests, live browser run (20 s test limit) |
| Bots and password guessing on the sign-in form | **Cloudflare Turnstile** on the password step, verified on the server (`lib/turnstile.ts`); fails closed if Cloudflare is unreachable or, in a production build, if the secret is missing. Supabase's own CAPTCHA switch is NOT used: it is project-wide and would also block the worker and customer apps. Limit: a direct call to Supabase's auth API skips the form, but a password alone opens nothing (code needed) and Supabase rate-limits it. | Built, unit tests, live run with Cloudflare's test keys |
| Leaked key in git (the Brevo key was one) | **gitleaks** job in CI over the full history (`.gitleaks.toml` allows only `.env.example` files and published local/test keys); **Dependabot** weekly (`.github/dependabot.yml`; Expo-pinned packages ignored). | Built; first CI run pending |
| Referrer leaks | `Referrer-Policy: same-origin` (the step-up page needs the page a form came from); other sites receive nothing. | Built, tested |
| Worker app: unneeded Android rights and plain-http | `app.base.json` via `expo-build-properties`: cleartext traffic off, R8 code shrinking and resource shrinking on in release builds; `SYSTEM_ALERT_WINDOW` and `WRITE_EXTERNAL_STORAGE` blocked. Checked in the generated manifest after `expo prebuild`; `src/lib/androidHardening.test.ts` fails if any is switched back. Already in place: session in the Android Keystore, `allowBackup: false`, https-only release servers, cached private photos cleared on sign-out, no logging of data. | Built, tested; needs a new EAS build to reach a phone |

**Deliberately not done, and why:** certificate pinning (breaks the app whenever Supabase rotates a certificate); root/jailbreak detection (easy to bypass, blocks honest users); Supabase CAPTCHA (would lock out both mobile apps); a fresh SMS code before a worker records cash (needs a server-side fresh-login rule, kept in OPEN-QUESTIONS); app lock and screenshot blocking in the worker app (need two new native modules and a new build; offered as an optional next step).

**Owner actions (cannot be done in code):** rotate the Brevo API key and the Expo token; delete `apps/admin/.env.local-backup` (git-ignored but holds secrets); create a free Turnstile site and set `NEXT_PUBLIC_TURNSTILE_SITE_KEY` and `TURNSTILE_SECRET_KEY` in Vercel (a production build refuses every sign-in until the secret exists); set `IDLE_LIMIT_SECONDS` only for tests (never above 1800); apply migration 0048 to DEV when ready; keep the Supabase dashboard settings from section 15 (OTP expiry, rate limits); authenticator-app MFA is free on every plan, session time limits need a paid plan. **15 Nov: Turnstile and the Vercel settings are done; the Brevo account must have "Authorised IPs" turned off (or the function cannot send mail) and `ADMIN_MAIL_FROM` must be a sender verified in Brevo.**

### 18.9 Admin portal: 13 Nov follow-ups

- **Idle-logout cookie:** `dha_active` is now cleared whenever nobody is signed in. Before, an old timestamp from an earlier session signed the next sign-in straight out. The idle limit stays 30 minutes.
- **A failed session check is not "not an admin":** a database or network fault shows a "try again" page; only a rejected or expired token goes to sign-in. The check still fails closed (nothing is shown).
- **Error pages never show internals:** `app/error.tsx` prints only a short reference (the digest); `app/not-found.tsx` shows no record details.
- **Independent audit (13 Nov, local stack, production build):** no critical findings. Checked and passed: nonce CSP with no inline script, `frame-ancestors 'none'`, `X-Frame-Options: DENY`, HSTS, same-origin referrer policy, HttpOnly + SameSite cookies, no service-role key or JWT in the browser bundle, `requireAdmin()` on every server action except the intentionally public invite acceptance, `/confirm?next=` rejects off-site addresses, bad ids and odd query strings return a plain page.
- **Open, needs a decision:** `admin_decide_verification` (approve or reject a worker or resident), `admin_set_review_hidden`, `admin_job_resume` and `admin_send_message` do not require a fresh code. Approving a worker gives access to residents' details (docs/OPEN-QUESTIONS.md, 13 Nov).
- **Open, low:** every detail-page view writes an audit row (duplicates on reload); the portal's own database calls have no timeout.
- **Not yet proven on a live site:** real emailed codes, Turnstile, the deployed headers and cookie flags over HTTPS.

## 19. Worker flow and visibility rules added 15 Nov (migrations 0056, 0057)

A worker with a job in progress may take another job. The quote is held back until the worker says how long the current job will take; until then it is hidden from the customer in `resident_quotes` and in the `quotes` table (policy `quotes_read`), and cannot be accepted, rejected or revised. Only one held quote per worker (otherwise a busy worker could lock many jobs), withdrawn after 30 minutes (`private.expire_busy_eta`). A per-worker advisory lock (`private.lock_worker_jobs`) serialises "start a job" and "claim another", so both cannot pass their check at once. `start_job` refuses a second job in progress. Found and closed by a 46-check API attack drill: a side door through the quotes table, a customer rejecting a quote they could not see, and a start-versus-claim race. A view runs the functions it calls with the reader's rights, so a helper used in a view needs `grant execute ... to authenticated` (the `private` schema is not exposed through the API).

## 20. Admin sign-in: Forgot password and takeover paths (20 Nov 2026, migrations 0068 and 0069)

- **Weakness found (19 Nov):** the emailed sign-in code and Supabase's own recover and magic-link mail go to the same inbox, so a stolen inbox was the whole key. Proven locally: the built-in recover reset an admin password with only the anon key and the inbox.
- **Fixes:** a trigger on `auth.users` refuses admin password changes that do not come through `admin_reset_confirm`; `admin_issue_challenge` requires a session whose sign-in method is a password; the new self-service reset has its own limits (1 a minute, 5 an hour per address, 5 tries, 10 wrong an hour lock), a Turnstile check inside the function, an audit row for every step and a full session kill on success.
- **Tested:** pgTAP (`admin_password_reset`, `admin_reset_skip_code`), 17 Deno tests and the reset attack drill (71 checks) with real GoTrue: recover, magic link and OTP sessions, direct password update, replay, wrong codes, locks, bot check and session kill.
- **Known limits (owner accepted):** the reset code and the sign-in code share an inbox, so an email break-in can still take over an admin; mitigation is the admin safety guide (2-Step Verification on the admin's mailbox). The "not an admin" message lets someone learn which addresses are admins, slowly. After a reset the first password sign-in skips the code once (10 minutes).
- No authenticator app (owner decision, 19 Nov).


## 21. Security audit and hardening (4 to 5 Dec 2026, migrations 0095 and 0096)

Owner request: audit the admin portal, the worker app and the customer app against ten common attack types, then fix what is not applied. Read-only audit first (code, 183 database functions sampled on every money, ID and sign-up path, storage policies, three Edge Functions, `npm audit`), then fixes.

**Result by attack type:** XSS secure (no HTML sinks, nonce CSP, image-only avatar route); IDOR secure (functions use `private.me(role)` and filter by owner, storage policies check the owner folder); broken access control secure (proxy, `requireAdmin()` in the layout, every action and the avatar route, and `is_admin()` in each database function; no function is granted to `anon` except `check_staff_invite`); exposed secrets secure in code (only the anon key and the Turnstile site key are public; no key found in tracked files; `google-services.json` is a client config); prompt injection N/A (no LLM in the apps; the screenshot reader is OCR and stays off); mass assignment secure (`register_profile` takes named fields and only `resident` or `worker`; app roles have no direct write grant except admin-only categories, areas and settings); price tampering secure (quote total is a generated column, cash is cash); fake payments N/A for online payments (dues are self-reported and staff confirm by hand: the rule is to check the bank or JazzCash statement before Confirm); races secure (`for update` job locks, per-user advisory locks, unique constraints); input validation secure (amount caps 9,999,999 quotes and 30,000,000 cash, text length caps and per-user upload caps all exist since 0032).

**Fixed 5 Dec:**
1. **CHANGED 6 Dec 2026: the owner replaced this with a 2-day sign-in limit (migration 0110); the text below is history.** **Session lifetime: HARD RULE, sign-in lasts until sign-out (owner, 14 Nov, 18 Nov and again 5 Dec 2026).** The audit found that a stolen session cookie or token works until the admin signs out (no expiry since 0051; the idle logout is off and is a cookie a thief also holds). I shipped a 12-hour server-side limit (**0095**); the owner rejected it ("make it hard code that admin portal sign in will last forever until they sign out"), so **0097** (applied on DEV 5 Dec) restored `public.is_admin()` and `private.admin_fresh()` with no age check and dropped `private.admin_session_max_age()`. Guards so it cannot creep back: pgTAP `admin_step_up` and `admin_second_factor` assert that a verification 13 hours and 400 days old still counts; `scripts/admin-session-rule.test.mjs` fails if the newest definitions mention `verified_at`, `fresh_at`, `now()` or `interval`, if `IDLE_LIMIT_MS` is not infinite, or if portal code shows expiry wording; CLAUDE.md "Hard rules". How a session still ends: the admin signs out, staff remove or suspend the account, or "Sign out other admins". **Accepted risk:** a stolen session lasts until then; the mitigations are the emailed code at sign-in, 2-Step Verification on the admin mailbox, no untrusted downloads or extensions on admin PCs, signing out on shared computers, and 2FA on the Vercel and GitHub logins.
2. **0096 (applied on DEV 5 Dec): storage name guard.** A restrictive policy on `storage.objects` (insert and update, app roles) refuses file names with a `..` folder, a leading slash or a double slash, in every bucket. Tests in `security_hardening`.
3. **Vercel firewall rule "Sign-in rate limit"** on the portal project: path contains `/signin`, 30 requests per 60 seconds per IP, then 429 (Hobby plan allows one rate-limit rule). Closes the "no per-IP limit on sign-in" item.
4. **Dependencies:** `npm audit fix` (lockfiles only) cleared cross-spawn, ws, terser and node-forge in the monorepo and the standalone portal: 0 advisories.
5. **Config guard** (`scripts/lib/config-guard.mjs`, run by `npm run safety:supabase` and the pre-push hook): fails if `admin-2fa` loses `verify_jwt = true` (it reads the token without checking the signature itself) or if any Edge Function omits `verify_jwt`.

**Corrections to the first audit pass (kept on purpose):** amount caps and per-user upload caps already existed (0032); the first pass said they did not.

**Customer app (read-only, `origin/main` ec43415):** no secrets, a client that refuses a `service_role` key, filtered reads only and writes through functions, no deep links or WebView, nothing logged. Open: PR #19 (keep the session out of Android backups) and PR #20 (shrink and obfuscate the release build) are mine and still wait for Shariq to merge; session storage on the phone and iOS Keychain use were not verified. Worker app: session in Android Keystore (SecureStore), backups off, cleartext off, R8 on (no change needed).

**Residual risks (accepted or the owner's to do):** the emailed code is the only second factor, so a stolen admin mailbox is a takeover path (turn on 2-Step Verification on each admin email; the same for the Vercel and GitHub logins, which control the portal); the DEV project still has static test OTPs (remove them only when production exists); Twilio Verify, Supabase session limits and a production project are not set up; the old Brevo key and the Expo token still need rotating; per-user caps on repeatable app actions (posting jobs, support requests) do not exist (low risk, every poster is ID-verified); eleven low-impact admin write functions (notes, call logs, replies, rule save) check `is_admin()` but not `admin_fresh()`, which since 0060 is the same test.

## 14. Dues payment screenshots and the screenshot reader (24 to 26 Nov 2026)

- **What the pictures hold:** a worker's payment screenshot shows names, account numbers and amounts. It is stored in the private bucket `dues-proof` (folder per worker, signed links for staff only, migration 0073). The repository is public, so no real screenshot may ever be committed (`fixtures/real/` and the accuracy reports are git-ignored).
- **Trust boundary of the reader:** the reader is the only place a screenshot is read by a program, and it runs on OUR machine. **No image leaves our own system** (Shariq, 25 Nov): no Claude, Google or hosted OCR. Open-source libraries are allowed. The reader logs ids and counts only, never what was read.
- **The reader cannot decide:** it returns fixed fields; the database function `dues_check_apply` applies the rules. Text written inside a picture cannot change a rule. The function is callable by the service role only (checked on DEV 26 Nov: anonymous and signed-in roles cannot run it or read `dues_payment_checks`; the table has no grants for any app role, the service role included).
- **The service-role key** is typed on the reader server only. It is a full-access key: never in git, chat, an app or a browser bundle. The inbound call is protected by a shared secret (`x-reader-secret`, constant-time compare) kept in Vault and on the server; a wrong secret gets 401.
- **Limits:** an edited screenshot can still pass a "matches" badge and it does not prove the money arrived; the admin keeps the final confirm. The reader refuses files over 5 MB (checked while downloading). One engine is shared, so reads take turns.
- **Status:** OFF (Shariq, 26 Nov). A later P2M integration would confirm payments from the provider's record instead.
- **Another AI tool in the repository:** Kilo Code and opencode edit the working tree at the owner's request. Review `git diff` before any commit; scan for keys (done 26 Nov, none found).

## 15. Payment detail and the customer Worker details screen (26 Nov 2026)
- **Payment detail (26 Nov, migration 0081):** `my_payment_detail` returns the worker's OWN screenshot path (`<worker id>/dues/<file>`, needed for a short-lived link; the storage policy `dues_proof_read` already allows exactly that folder) and never the automatic check. A payment that is not the caller's looks the same as one that does not exist. The app turns only a path of the exact own-folder shape into a link (`isOwnProofPath`). The function is worker-only, anon has no execute.
- **Customer worker screen (PR #21):** it adds no new data: phone and visit time still arrive only after the quote is accepted (`unlockedPhone`, unchanged and tested); the job card uses `getJob`, which the resident can already read.
- **Copying secrets between folders is refused** by the permission check and is against the customer-repo rule (config only from the vault): see docs/ENVIRONMENTS.md, 26 Nov.

## 22. Tenant isolation audit (5 Dec 2026)

Owner request: "make sure users only access their own data, close all the doors". Result: **no hole found**; no application code or migration changed because of it. The proof is a permanent test plus read-only probes. (Same day, other session: section 21, migrations 0095 and 0096, and the later removal of the 12-hour admin session limit by migration 0097; the owner rule is that a verified admin session lasts until sign-out.)

- **What was checked** (catalog and tests on the hosted TEST project, fake data only; live DEV by read-only probes):
  - **Reach:** 33 public tables and views are readable by app roles, with 45 policies. All 44 tables created by migrations have row level security. Signed-in users can write directly only to `app_settings`, `categories` and `service_areas`, and each has an `is_admin()` policy. Everything else is written through RPCs.
  - **Owner-run views:** `resident_jobs`, `resident_quotes`, `worker_feed`, `worker_jobs` and `categories_with_counts` run with the owner's rights on purpose. Each filters on `auth.uid()` inside its own SQL (read on 5 Dec). A resident's phone and plot reach a worker only through `job_private` and `profiles` joins that require `accepted_worker_id = auth.uid()`. **A new view must do the same, or use `security_invoker`.**
  - **Functions:** 157 public functions are callable by signed-in users; every `SECURITY DEFINER` one sets `search_path`. Four have no caller check a pattern search can see and were read one by one: `admin_save_settings` (a wrapper over the checked one), `check_staff_invite` (SHA-256 token compare, returns true or false), `confirm_cash_resident` (always raises), `is_filed_bill` (yes or no for a file path).
  - **Anonymous:** four functions are callable (three trigger functions and `check_staff_invite`). Live DEV with the public key: 0 tables, 0 functions, no row, every bucket listing empty (`node scripts/audit/anon-probe.cjs apps/worker/.env`).
  - **Admin doors:** all 68 `admin_*` functions refuse a resident and a worker (42501). `admin_session_status` and `admin_step_up_status` answer only `not_admin`.
  - **Also:** git history of 298 commits on every branch (no secrets; no env, key or keystore file ever committed), live portal headers and exposed paths (`/.env`, `/.git/config`, source maps), `npm audit` 0, CORS (no Edge Function sends an `Access-Control-Allow-*` header, so no browser origin is allowed), passwords (bcrypt in Supabase Auth and in the reset path, 12 to 72 characters checked on the server and again in the database).
- **The test: `supabase/tests/tenant_isolation.test.sql`** (dev `5ddb2a5`). Two residents and three workers; the owner's two jobs are taken through the real RPCs to in progress and to finished with cash and a report. A stranger resident, an approved worker in the same category and phase who is not on the jobs, and an approved worker in another phase then:
  1. read 33 places that hold the owner's or the winner's data (tables, views, notifications, storage files): all empty;
  2. run 64 attacks each (direct updates, deletes and inserts on 18 tables, including a user promoting their own profile, plus every RPC that takes an id, with the owner's ids): a fingerprint of everything touchable is identical afterwards. An attack that fails for a malformed reason (wrong column or signature) fails the test instead of counting as a refusal;
  3. call every `admin_*` function: all refuse.
  The real owners are checked before and after (positive control), so a broken fixture cannot fake a clean result. **It was proved able to fail:** six deliberate sabotages each turned it red (an open read policy on `job_private`, an open update policy on `addresses`, an open update policy on `profiles`, `is_job_owner` always true, an open `identity` bucket policy, a new `admin_*` function without a check). pgTAP is 63 files, all green on TEST.
- **Rule for the future:** every new table, view, storage bucket or id-taking function must be added to `tests.visible()` or `tests.attack()` in that file; a new `admin_*` function is covered automatically. Run: `node scripts/test-db-hosted.cjs --only tenant_isolation`. Prove it still fails: copy the file, add one hole before the marker `-- ... 1. the owners`, run the copy (it must go red), delete the copy.
- **Doors left as they are (no exploit; OPEN-QUESTIONS 41 to 47):** `anon` holds database privileges on `cron.*`, `extensions.*` and `storage.*` objects and may execute three trigger functions (`audit_log_immutable`, `cash_records_write_once`, `set_updated_at`). The API does not expose those schemas, so nothing is reachable; a revoke migration (0100) is defence in depth and needs the owner's go for a DEV push. The Supabase Auth minimum password length is 6 in `config.toml` (the portal and the database already require 12); the hosted dashboard value was not visible.
- **Limits of this audit:** TEST uses simulated sign-in claims (no real OTP login on DEV); hosted dashboard settings (Vercel environment variables, Auth rate limits, leaked-password protection, key ages) were not visible; the customer app was not tested (the database rules hold whatever the app does); this is not a penetration test.
- **Other changes the same day:** `admin-2fa` and `admin-password-reset` now pin supabase-js 2.118.0 like `send-push` (`2c37bdd`, deno tests 15 and 17 pass, **committed but not deployed**: a function deploy needs the owner's go). The unused-dependency scan found no safe removal (the candidates are peers of Expo Router, React or TypeScript); major upgrades (ESLint 10, TypeScript 7) were skipped as risky with no security reason.

## 23. Analytics exports (9 Dec 2026, migrations 0111 and 0114)

- `admin_analytics_export` is staff only (`is_admin()`, 2-day session), 10 exports per admin per hour (errcode 54000),
  one `analytics_exported` audit row per export, at most 10,000 rows.
- Columns are chosen in the database; never a phone, CNIC, email, address, plot, lane, payment reference, file path,
  audit payload or free-text reason/note (0114 removed `waive_reason`; pgTAP fails on any such column name).
- The portal writes CSV cells with a leading `'` before `=`, `+`, `-`, `@`, tab or carriage return (formula injection),
  sends `Cache-Control: no-store` and `nosniff`, and links to exports only with plain links (no prefetch).
- Aggregates never show resident or worker contact details; worker names appear only in staff-only rankings.

## 24. Admin route protection re-check (15 Dec 2026)

Every portal page and view now calls `requireAdmin()` itself. Before this, thin pages and views trusted the shared `(portal)/layout.tsx` (and the server actions) to run the database check. Next.js keeps a layout mounted between client-side navigations, so a page reached that way was not re-checked after the account was suspended or demoted, or after the 2-day emailed-code window expired. `requireSession()` is now internal to `apps/admin/src/lib/auth.ts`.

- `scripts/admin-routes.test.mjs` guards the rule: every page under `app/(portal)` must call `requireAdmin()` directly or render a guarded view, the layout and every route handler must call it, and no portal page, view or feature may fall back to `requireSession()`. It runs in `npm run safety:test`.
- Verified against a production build on 15 Dec: unauthenticated `/dashboard`, `/jobs`, `/analytics/export`, `/avatar` and unknown paths all return `307` to `/signin`; `/signin` and `/accept-invite` are the only public pages. The response carried a per-request CSP nonce, HSTS, `X-Frame-Options: DENY`, `nosniff`, `no-store`, Referrer-Policy, Permissions-Policy and COOP/CORP. The CSP nonce was present on the rendered script tags.
- Hosted TEST drills, 15 Dec: `challenge-admin-session-local.cjs --hosted` 50/50 (including 47 hours old works, 49 hours old refused), `challenge-admin-reset-local.cjs --hosted` 71/71, `test-db-hosted.cjs --only admin` 22/22 files, `npm run safety:test` 46/46. TEST was reset afterwards.
- The accepted reset-enumeration limit in section 20 is unchanged: the public reset endpoint says when an address is not an admin. The drill tests it as a known limit.
- Dependency audit on 15 Dec: the admin portal's production dependencies had no listed advisory. The remaining `npm audit` findings are in Expo/worker tooling (`css-what` via `react-native-svg`, `minimatch` via `@expo/fingerprint`), not the portal.

## 25. CNIC exposure audit and profiles own-row rule (17 Dec 2026, migrations 0122 and 0123)

- Finding: no path lets anyone but the owner or a verified admin read a full CNIC. The CNIC is only in `profiles.cnic` (format `99999-9999999-9`); none of the DEV values appears in any other table; no view reads the column; the nine functions that touch it are either `is_admin()`-guarded (and return it masked) or scoped to `auth.uid()`; only `notifications` is in the Realtime publication; the `identity` bucket is private, read by admins only, no update or delete.
- Risk closed: a verified admin's token could read every full CNIC (and phone, email, date of birth) straight from the REST API, outside the portal. **0122** adds `admin_avatar_paths(uuid[])` (staff only, at most 200 ids, picture paths only) for the portal's last direct read; **0123** changes `profiles_read` to `id = auth.uid()`. The apps read only their own row and are unaffected; views and security-definer functions are unaffected.
- Guard: `supabase/tests/cnic_exposure.test.sql` sweeps every readable table/view and every executable function (nulls, then each victim id) as anon, another resident, another worker, a password-only admin, the job partners and a verified admin, and fails on any full CNIC; controls prove it can find one; structural checks (no CNIC column elsewhere, no view on it, read policies own-row only, identity bucket private). `admin_avatar_paths.test.sql` covers the function and the own-row rule.
- Rule: new portal reads of people go through an `admin_*` security-definer function; never `from('profiles')` in the portal.

## 26. GitHub branch protection and CI (17 Dec 2026, owner "do this also" after the audit)

- **CI had been dead since 24 Nov.** A step name in `.github/workflows/ci.yml` held `: ` in an unquoted plain scalar, so GitHub rejected the file ("error in your yaml syntax on line 97") and no job started: 100 of 100 runs failed with zero jobs. Quoted in `3cd9561`; the next run passed all five jobs. A workflow that never starts looks like "failure" with no jobs: if every run is red and has no jobs, read the run page for "Invalid workflow file" (a YAML parse with the `yaml` package finds it locally).
- **Monorepo `main` (production)** is protected: pull request required (0 approvals, one maintainer cannot approve their own PR), the five CI checks required by their job names (`Worker app, admin portal and scripts`, `Secret scan (gitleaks)`, `Database tests (pgTAP)`, `Edge Function tests`, `Screenshot reader tests`), no force pushes, no deletion. Admins are NOT bound (`enforce_admins` false), so the owner can still bypass in an emergency. If a job is renamed in `ci.yml`, change the required name in GitHub too, or every PR stays blocked.
- **Standalone admin portal `main`** (Vercel deploys it on every push): no force pushes and no deletion only. It has no CI and a direct push is how it ships, so no PR or check is required.
- `dev` is not protected (daily work). Reviews are not required.

## 27. Admin sign-in ticket and failed-code monitoring (19 Dec 2026, migrations 0128 to 0130)

- **Risk (stated exactly):** Turnstile runs in the portal, so someone with an admin's PASSWORD can call Supabase's sign-in address directly, request emailed codes and burn the admin's wrong-code allowance (lock-out of up to an hour). It is never a way in: the emailed code is still required. Full analysis: docs/ADMIN-SIGNIN-ABUSE-PROPOSAL.md. Owner (19 Dec): D approved, B (raise the limit) rejected, A (ticket) approved in principle.
- **D, live (0128):** dashboard card from `admin_signin_code_watch()` (staff only, read only, no email, phone or IP).
- **A, built, OFF on DEV, on TEST with the hook enabled (0129, 0130):** a public Edge Function checks Turnstile itself and writes a one-time ticket (60 s, SHA-256 of the lower-cased email, single use, 20 an hour per address); `public.custom_access_token_hook` refuses an admin PASSWORD sign-in without a live ticket (403). Workers, customers, token refresh, recovery, magic link, otp and non-admin accounts are untouched. Fails OPEN on an internal error (an admin password alone opens nothing). Supabase's project-wide CAPTCHA stays off on purpose (it would block the worker and customer apps).
- **Proof:** ticket pgTAP (the checks; 7 failed against a broken always-allow hook), deno tests, and real sign-ins on TEST: 15 of 15 (`scripts/challenge-signin-ticket-hosted.cjs`), admin session drill 50/50 and admin reset drill 71/71 with the hook on.
- **Findings (read before enabling anywhere):** (1) a rebuilt project lacks USAGE on schema public for `supabase_auth_admin`, so with the hook on EVERY sign-in fails 500 "Error running hook": migration 0130 grants it; after any reset, re-run the drill. (2) Supabase Auth rolls back the hook's DB writes when it refuses, so no audit row is kept for a refusal; monitor 403 on the token call in the Supabase Auth logs. (3) A ticket is bound to the email, not the browser; 20 tickets an hour could be burned by 20 Turnstile solves (visible, costly). (4) With the hook on, scripts must fetch a ticket first.
- **Rollout and rollback:** docs/ADMIN-SIGNIN-TICKET-PLAN.md section 6. Never enable the hook before the portal switch is on. Rollback = switch the hook off (dashboard) and empty the setting. Not yet verified: the real Turnstile path through the portal, another device, rollback.

## 28. Worker app audit (18 and 19 Dec 2026, migrations 0124 to 0126)

- **Passed:** no direct table writes from the app; session in SecureStore; `allowBackup` false; cleartext off in release; push token deleted and image cache cleared at sign-out; suspension takes effect through Realtime; no secrets in git; typecheck, lint and 457 tests green at the start.
- **Fixed:** (1) upload caps counted every file ever uploaded, which would lock a weekly dues payer out of paying (and so into suspension) after about a year: 0124 counts the last 30 days, same caps, same who-may-upload rules. (2) No limit on `file_report` (spam against a worker or staff): 0125, 3 open per person per job (unsafe exempt) and 10 per day. (3) No crash reports: 0126, our own `client_errors` table, insert only through `log_client_error` (signed-in, cut texts, 30 per hour and duplicate suppression), read only by verified staff through `admin_client_errors` (no phone or name), deleted after 90 days. (4) No offline message: offline bar in the app.
- **Proof:** each pgTAP file failed against the old rule or a broken copy (`upload_caps_rolling` 5 of 12, `report_limits` 4, `client_error_log` 3) and passes now; all 82 pgTAP files green on TEST on 18 Dec.
- **Open:** (sign-out scope: decided 22 Dec, section 29); moderate npm advisories in build tools only; not built: app lock, screenshot blocking, certificate pinning, root detection, iOS push.

## 29. Worker app sign-out and saved session (22 Dec 2026, no migration)

- **Sign-out ends only this phone's session** (owner's decision; before, every phone). The push token is removed first; the server call stops after 5 seconds. With an expired session, or when the server cannot be reached, the saved session is deleted from the phone directly. In that case the server is not told, but the phone keeps no token.
- **After SIGNED_OUT** the cached photos and a waiting error report are cleared, so nothing reaches the next person on that phone.
- **Accepted risk:** a lost phone cannot be signed out from the worker's other phone.
- **Saved session:** still in SecureStore, now in two slots; signing out clears both slots and the layout of earlier versions.

## 30. Unused stored files and privilege drift (22 Dec 2026, migrations 0136 and 0137)

- **Unused files, dry run only (0137).** `private.storage_orphan_report()` lists files in `job-media`, `dues-proof` and `worker-media` that are older than 48 hours and that no table points at. It cannot delete, no app role or `service_role` can call it, and `identity` and `report-media` are never listed. Run it with `scripts/audit/storage-orphans.sql`.
- **Before anything is ever deleted, in this order:** (1) read the dry run on DEV with the owner; (2) open 10 samples of every kind and confirm nothing uses them; (3) the owner decides about `bill` files: a replaced bill looks exactly like an abandoned upload, so they are treated as **evidence and stay** until then; (4) an off-site file backup exists and a restore was tried; (5) a new migration and a small function that deletes through the Storage API (deleting rows of `storage.objects` leaves the file behind), at most 200 files a night, only files listed on two runs 7 days apart, checked again right before each delete, every name written to a log, with an off switch; (6) start with `profile_media` and `job_file` only.
- **Privilege drift.** `supabase/tests/privilege_guard.test.sql` lists every public view with its `security_invoker` setting, the `quotes` columns the worker app needs, what `anon` may reach, and the shape of every `admin_*` function. `scripts/audit/check-db-parity.cjs` checks the same on a hosted project and lists every structural difference between two projects.

## 31. Number counters and System status (22 Dec 2026, migrations 0138 and 0139, on DEV and TEST)

- **0138:** the app roles have no rights on sequences. A new migration that adds a sequence grants what it needs itself.
- **0139:** `admin_system_status()` was replaced for speed only. Still `is_admin()` first; checked on DEV: `anon` cannot execute it.
- **Customer app, pull request #32 (not merged):** opened without a connection, the app signed the customer out; a retried post could create a second job.

## 32. Deleting unused stored files (23 Dec 2026, migrations 0140 and 0144, function `storage-cleanup`; OFF on DEV)

- **State:** OFF on DEV, on TEST and by default in any new project. DEV has 0140, 0144, the function and the Vault entries; it was switched on for about an hour on 23 Dec and off again (owner's yes) after a review, before the first night run. No screen changes the switch. **To switch off:** set `storage_orphan_cleanup_enabled` to `false`; nothing else is needed.
- **What the review found (0140), corrected by 0144 (DEV and TEST, 23 Dec):** (1) the 48 hours counted from the **upload**, so a photo in use until today could be deleted the same night; (2) bills from before 0140 were protected by their storage date, which a restore from a backup renews; (3) two runs at the same time could release each other's claims, so 60 files were deleted and 50 audited on TEST. **Never switch the cleanup on without 0144.**
- **First run on DEV, called by the database:** the one unused file (a test photo in `worker-media`) was deleted and audited, then restored from a backup, byte for byte the same. The restored copy is still unused, so a later night deletes it again.
- **Backup:** `job-media`, `dues-proof` and `worker-media` of DEV (120 files, 15 MB, with sha256 list) on the developer's PC, `C:\Users\Abdullah Ali\dha-storage-backup-dev-2026-12-23`, outside the repository. One copy, made by hand: production needs a regular one.
- **What it may delete:** files in `job-media`, `dues-proof` and `worker-media` that were found unused for 48 hours on end, at most 50 a night (03:10 Karachi). Never `identity` or `report-media`. Every night notes the unused files in `private.storage_unused_files`, also while the switch is off; a file that is used again loses its mark, and if the nights stop for more than 36 hours the count starts again.
- **Bills:** a replaced bill is evidence. From 0140 on its old path is written down and kept (`private.storage_kept_files`). An unused bill stored **before** 0144 cannot be told from an abandoned upload, so 0144 writes its path into the same list and it is never deleted.
- **How:** the database chooses the files and writes them down first; the function deletes them through the Storage API (SQL alone would leave the file behind); the database then checks which are really gone and writes one `storage_orphan_deleted` audit row each. If the function dies halfway, the next run records what it did. A second run gets no file while the claims of the first are younger than 10 minutes.
- **Access:** `service_role` only, plus a shared secret from Vault. `anon`, residents and workers are refused.
- **Tried for real on TEST** (function on the developer's PC): wrong secret 401; switch off, nothing deleted; switch on, the old file gone from storage, the new one still there. The CDN can serve a copy for a short time after.
- **Known limit:** a file that starts being used in the second between the choice and the delete would be lost. The 48 hours make that very unlikely; there is no lock for it.
- **To switch it on in another project (each step needs the owner's yes):** (1) steps 1, 2 and 4 of section 30 (dry run read, samples opened, file backup restored once); (2) 0140 and 0144 on the project (DEV: done); (3) deploy `storage-cleanup` (DEV: done); (4) Vault entries `storage_cleanup_url` and `storage_cleanup_secret` (DEV: done); (5) let at least two nights pass, so the list of unused files fills; (6) set the switch to `true`; (7) read the audit rows the next morning.

## 33. Who sees what on a job (23 Dec 2026, migrations 0145 to 0147)

- Reports, staff flags and the reasons of a cancellation request are for staff only. The other person on the job gets no trace of them, also not through the API.
- The customer's phone, plot and floor are given to the accepted worker only while the worker is active, and until 7 days after the job is completed.
- A review hidden by staff is left out of the worker's average and of the public profile.
- Limits against misuse: 5 unanswered quotes per worker, 6 photos per report, 10 phones per person, 6 document updates a day.
- Tests: `worker_privacy_and_files`, `worker_dues_rules`, `worker_quotes_reports_notices`. Each was run against the old functions as well and failed there.

## 34. "I feel unsafe" (23 Dec 2026, no migration)

- A report of kind `unsafe` is never blocked by the report limits and comes first in the staff list.
- The customer app only dialled 1092, so DHA staff did not hear of it. Customer pull request #35 files a report too, with or without the call (open, waits for Shariq).
- **Sent without a call means: a ringing phone can give the person away.** The case page then says not to phone the customer first, and the call buttons move out of the red box. The report's text says it as well, for staff who read only that.
- The portal recognises such a report by its sentence, because no column exists for it. The sentence and the check must be changed together (`isQuietAlert`, `unsafe_report_alert_only`).
- Open: what staff should do instead of phoning ([OPEN-QUESTIONS.md](OPEN-QUESTIONS.md), 23 Dec).
