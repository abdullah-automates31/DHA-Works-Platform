# Admin portal (apps/admin)

Staff-only web app: Next.js 16 (App Router, TypeScript strict) in the npm workspace, one Supabase backend. UI source of truth: the Claude Design canvas "DHA Works - Admin portal" (screens A01 to A15, one shared stylesheet; `apps/admin/src/app/admin.css` is that stylesheet unchanged apart from the font variable). Business rules live in the database; the portal prepares requests and shows refusals.

## Status (updated 13 Nov 2026)

| Phase | Scope | State |
|---|---|---|
| 1 | Sign-in with emailed code (A01), worker queue and review (A03, A04), resident queue and review (A05, A06); database 0037 to 0039; Edge Function `admin-2fa` | **Built and tested locally.** Migrations 0037 to 0039 are on hosted DEV (7 Nov, verified). The `admin-2fa` function is deployed on DEV (7 Nov) with its Brevo secrets; DEV has no admin account yet. |
| 2 | Reports and case detail (A07, A08), jobs and job detail with staff cancel (A10, A11), cancellation requests, helpline log (A09) | **Built and tested locally (8 Nov):** migration 0041. On hosted DEV (applied 7 Nov). |
| 3 | Dashboard (A02, migration 0040), users and person page (A12, A13), reviews (A15), settings with categories, phases, helpline, windows and staff invites (A14), invite acceptance page | **Built and tested locally (8 Nov):** migrations 0040 and 0042. On hosted DEV (applied 7 Nov). |

## Sign-in (docs/SECURITY.md section 16)

Email + password (plus the Cloudflare Turnstile bot check, verified on the server), then a **six-digit code emailed by the Edge Function `admin-2fa`** (migration 0055, owner decision 15 Nov; it replaced the authenticator app of 0052). The code is made and checked inside the database (`admin_issue_challenge`, `admin_verify_code`): six digits, valid 10 minutes, 5 tries per code, one new code a minute, 5 an hour, and a lock after 10 wrong tries in an hour. A correct code marks the session verified and fresh (`admin_verified_sessions`); `is_admin()` requires that mark, so a password alone opens nothing. **A verified session lasts 2 days, then a new emailed code is needed (owner, 6 Dec 2026, migration 0110; before that it lasted until sign-out); idle logout is off.** Since 0060 (18 Nov) the code is asked only at sign-in: `private.admin_fresh()` accepts any verified session, and the step-up page `/confirm` exists but is not reached. Because the mailbox is now the second factor, anyone who can read the admin's email and knows the password gets in (weaker than an authenticator app; the choice is the owner's). The authenticator functions of 0052 (`admin_mark_session_verified`, `admin_register_totp`, `admin_reset_totp`) remain in the database with their own strict rules but the portal no longer calls them, and `/signin/enroll` was removed. **The email is sent through Brevo** (`ADMIN_MAIL_API_KEY`, and `ADMIN_MAIL_FROM` which must be a verified Brevo sender). **Known blocker (15 Nov):** the Brevo account has "Authorised IPs" switched on, so Brevo answers 401 "unrecognised IP address" to the function and no email leaves; turn IP blocking off at app.brevo.com/security/authorised_ips. Admin accounts are created only by an existing verified admin (`invite_staff`, one-time token in the link after `#`, `accept_staff_invite`). The first admin is seeded by SQL (local: `supabase/dev/seed_local_admin.sql`).

## Screen to backend map (phase 1)

| Screen | Database |
|---|---|
| A01 sign-in + code | Auth password sign-in, `admin-2fa` function, `admin_verify_code`, `admin_session_status` |
| A02 dashboard | `admin_dashboard(p_range)` (0063: current counts, eight job stages, prioritised needs-attention list, period figures and recent activity; read-only, verified admin only) |
| A03 / A05 queues | `admin_verification_counts`, `admin_verification_queue` (search, filter, paging; never returns a CNIC) |
| A04 / A06 review | `admin_verification_detail` (masked CNIC, audited), signed URLs from the `identity` and `worker-media` buckets (5 minutes), `admin_decide_verification` |
| Suspend / reactivate (A13) | `admin_set_account_status` |
| A07 reports list | `admin_reports_counts`, `admin_reports_list` (open / resolved / all, kind, search; unsafe first) |
| A08 case | `admin_report_detail` (phones for call-back, audited), `admin_report_decide` (keep open / warning / suspend / close), `admin_report_add_note`, `admin_report_log_call`; photos from `report-media` by 5-minute signed URL |
| A10 jobs | `admin_jobs_counts`, `admin_jobs_list` (status, grouped stage (0063), phase, category, posted today, search) |
| A11 job | `admin_job_detail`, `admin_cancel_job`, `admin_job_resume`, `admin_job_replace_worker`; photos and voice from `job-media` |
| Cancellation requests (/jobs/cancellations) | `admin_cancellations_list`, `admin_decide_cancellation` (approve cancels the job; decline needs a note) |
| A09 helpline log | table `helpline_calls` (staff-only, no grants), `admin_log_call`, `admin_helpline_summary`, `admin_helpline_list`, `admin_helpline_callback_done` |
| A12 / A13 users | `admin_users_counts`, `admin_users_list`, `admin_user_detail` (masked CNIC, audited), `admin_add_staff_note`, `admin_send_message` |
| A15 reviews | `admin_reviews_list`, `admin_set_review_hidden` (hidden reviews leave the worker average; a trigger recomputes it) |
| A14 settings | (0064: `admin_rules_get`, `admin_rules_save`, `admin_audit_list`, `admin_staff_activity`, `admin_signout_other_admins`, `admin_system_status`), `admin_settings_get`, `admin_save_settings`, `admin_add_category`, `admin_update_category`, `admin_set_phase_active`, `admin_staff_list`, `admin_remove_staff`, `invite_staff`, `revoke_staff_invite` |
| /accept-invite (public) | the invited person signs up with email + password, then `accept_staff_invite` (one-time token) |

## Run it locally

**Update 20 Nov 2026:** Docker and the local stack are retired (no Docker). The steps below are history; the apps use hosted DEV and tests use the hosted test project (see docs/ADMIN-PORTAL.md, "Testing without Docker").

1. Docker + `npm run db:local -- start` (fake people, jobs, reports, reviews and calls for the new screens: also run `supabase/dev/seed_local_operations.sql`;), then `docker exec -i supabase_db_dha-works psql -U postgres -d postgres < supabase/dev/seed_local_admin.sql` (fake staff `admin@dha-local.test`, fake queue).
2. `supabase functions serve --env-file <file with ADMIN_MAIL_MODE=dev-log>`: the code appears in that log (the mode is refused for any hosted address).
3. `apps/admin/.env.local` (git-ignored): `NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:55321` and the local anon key. `npm run admin` and open http://localhost:3000.
4. Checks: `npm run admin:typecheck`, `admin:lint`, `admin:test`, `admin:build`; database `npm run db:local -- test db`; `deno test` in `supabase/functions/admin-2fa`; attack drill `node scripts/challenge-admin-session-local.cjs` (46 checks, local stack only).

## Rules to keep

- Never use the service-role key in the portal; it acts only as the signed-in staff member.
- Every page and action starts with `requireAdmin()`; the proxy (`src/proxy.ts`) only refreshes cookies and redirects the signed-out.
- New admin database functions: `is_admin()` first, plain-English refusals (`P0001`), audit row, explicit grants, pgTAP for the wrong callers (password-only admin, resident, worker, anon).
- No `select('*')`, paged lists, short-lived signed URLs only, nothing sensitive in URLs.
- Step-up (11 Nov, migration 0048; switched off by 0060, 18 Nov; the portal screen was removed 17 Dec): `private.admin_fresh()` now accepts any verified session, so no function raises `confirm with a new code` any more and the portal has no `/confirm` page. In the portal every action returns `refusal(error)`, which turns a database refusal into a sentence. If a step-up is ever wanted again, it needs the owner's word, a new screen and a new `admin_step_up` test.
- Idle logout is OFF (owner, 14 Nov): `IDLE_LIMIT_MS` in `src/lib/idle.ts` is `Infinity`, so staff are not signed out for inactivity. A value of 5 or more in `IDLE_LIMIT_SECONDS` turns it on for tests only. The idle cookie (`dha_active`) is not a security control: a thief who copies the cookies copies it too.
- **CHANGED 6 Dec 2026: the owner replaced this with a 2-day sign-in limit (migration 0110); the text below is history.** **Session lifetime (owner rule):** a verified admin session lasts until sign-out (owner rule, reaffirmed 5 Dec 2026; migration 0097 removes the short-lived 12-hour limit of 0095; idle logout is off). History: 0051 (14 Nov) removed every expiry; 0095 added a 12-hour limit on the morning of 5 Dec ("fix it" after reading about stolen cookies) and the owner reversed it the same day. Do not add an expiry again without the owner asking.
- **Expired code sends a new one by itself (10 Dec 2026, owner report:** "the code dont arrive at first time"): after the 2-day limit, `requireAdmin()` sent the session to `/signin/code`, but only the password step asked `admin-2fa` for a code, so nothing was emailed until "Send a new code" was pressed. Now an expired session goes to `/signin/code?s=send`; the code page asks for one code (`lib/adminCode.ts`, server-only) and reloads as `/signin/code` (or `?s=notsent` if it failed; a 429 counts as sent because one code a minute is allowed), so a refresh does not send another. Rule and test: `lib/codeRequest.ts`, `codeRequest.test.ts`. Monorepo `dev` `300790d`, standalone portal `main` `769e634` (Vercel). No migration. Not yet seen live: it shows on the first sign-in after a session expires.
- **Sign-in rate limit at the edge (5 Dec):** a Vercel firewall rule "Sign-in rate limit" (path contains `/signin`, 30 requests per 60 s per IP, then HTTP 429) on project `dhaworks-admin-portal`. The Hobby plan allows one rate-limit rule. It sits in front of the Turnstile check and the database limits on codes and resets.
- Sign-in bot check: `NEXT_PUBLIC_TURNSTILE_SITE_KEY` (public) and `TURNSTILE_SECRET_KEY` (server only, Vercel). A production build without the secret refuses every sign-in. Cloudflare's published test keys (`1x00000000000000000000AA` / `1x0000000000000000000000000000000AA`) always pass and are for local runs only.

## State on 13 Nov 2026 (release candidate `admin-v0.9.0`; see docs/RELEASES.md and docs/ADMIN-QA.md)

- **All screens A01 to A15 work on the local stack and are click-tested in a real browser** (fake data). Migrations 0037 to 0050 are on hosted DEV (0049 step-up for five more actions, 0050 quieter view audit and trigram search indexes); `admin-2fa` is deployed there. The portal is **not deployed** (no Vercel project yet). Real emailed codes, the Turnstile bot check and the deployed site are **not yet proven**. Local checks: typecheck, lint, 76 unit tests, production build (17 routes), attack drill 39/39.
- An independent audit (13 Nov) found no critical problems; its fixes are in. Findings still open are listed in docs/ADMIN-QA.md.
- **Owner items before going live:** Vercel project (root `apps/admin`), Turnstile site key and secret, a mail provider key for `admin-2fa` (rotate the exposed Brevo key first), a DEV admin email, rotate the Expo token, delete `apps/admin/.env.local-backup`.
- **Open decisions:** (1) the invite link is shown once on screen and is **not emailed**; should the portal email it? (2) done 14 Nov: approving or rejecting a worker or resident, hiding a review, resuming a job, sending a message and deciding a report case now ask for a fresh code (migration 0049). (see docs/OPEN-QUESTIONS.md).

## Behaviour added after the first build (11 to 13 Nov)

- **Idle logout cookie:** `dha_active` is cleared by `src/proxy.ts` whenever nobody is signed in (`staleActive` in `src/lib/idle.ts`), otherwise the next sign-in read an old time and was signed straight out ("signed out after 30 minutes").
- **Forms keep what was typed:** `ActionForm` (`src/components/FormKit.tsx`) keeps the text in memory after a refusal and in `sessionStorage` (this tab, 15 minutes) for the trip to `/confirm` and back; a save clears it. The report decision form does the same for its choice and reason. A form that bypasses `ActionForm` must do this itself.
- **A failed session check is not "not an admin":** `requireAdmin()` shows the "Something went wrong, try again" page on a database or network fault (`statusFailure` in `src/lib/status.ts`) and redirects to sign-in only for a rejected or expired token.
- **Error and not-found pages:** `src/app/error.tsx` (friendly text, Try again, no error details, a short reference) and `src/app/not-found.tsx`.
- **Accessibility and layout:** `<main id="main">` landmark and a skip link in the portal layout; every select has an accessible name (`FormKit` passes the field label); visible keyboard focus and a `prefers-reduced-motion` rule in `admin.css`; Sign out stays reachable below 1000 px; `.tbl.compact` for tables beside a side column; the sign-in shell stacks notices above the form (`.si-col`).
- **Speed:** `/_next/static/*` keeps Next's long cache (pages and data stay `no-store`, see `next.config.ts`); the crest image is 128 px; each page has its own title ("Workers | DHA Works Admin").

## Local testing notes

- `apps/admin/.env.local` points at **hosted DEV**. For local tests start the portal with the local URL and anon key as environment variables (the file's values are overridden), or you will click through hosted DEV data.
- Emailed codes in `ADMIN_MAIL_MODE=dev-log`: if the `supabase functions serve` log file is stale, read the newest code from `docker logs supabase_edge_runtime_dha-works`.
- Codes are limited to 1 a minute and 5 an hour per account. Local reset: `delete from public.admin_factor_challenges;`. To force the step-up prompt: `update public.admin_verified_sessions set fresh_at = now() - interval '30 minutes';`.
- Production-build check without disturbing the dev server: `NEXT_DIST_DIR=.next-prod` plus the local env variables, `npx next build`, then delete `.next-prod` and `git checkout apps/admin/tsconfig.json` (the build rewrites it).

## Report tracking and timed suspensions (14 Nov 2026, migration 0053)

- The case screen has a **Case progress** bar: Submitted, Under review, then Action taken or Closed (the same three steps the reporter sees in the app) and a line saying what the reporter is told: received, opened, resolved; only whether action was taken, never what it was or anything about the other person.
- **Suspending** (Users screen) has an optional **Days** box (1 to 365; empty = until staff reactivate). The person is told the reason and the end date, is signed out, and the account reactivates itself on the end date (the person is told). The user screen shows the end date. A suspension made from a report decision has no end date.
- The reporter and the person suspended are notified by the database (docs/DB-API-DESIGN.md, 0053); staff do not send anything by hand.

## Deployment and the standalone repository (15 Nov)

- The portal is published as its own repository, `abdullah-automates31/Dha-Works---Admin-Portal` (local `C:\Users\Abdullah Ali\DHA Works - Admin Portal`, only `main`), and is deployed from it on Vercel: https://dhaworks-admin-portal.vercel.app (Vercel project `dhaworks-admin-portal`, Hobby plan). Its database types live in `vendor/supabase/database.types.ts`. A change made in `apps/admin` here must be copied into that repository too (same file names under `src/`); a push to its `main` deploys.
- Vercel settings (Production): `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY` (DEV project values), `NEXT_PUBLIC_TURNSTILE_SITE_KEY`, `TURNSTILE_SECRET_KEY`. The `NEXT_PUBLIC_` values are built into the page, so change them and then redeploy. Never the service-role key. A second, failed Vercel project `dha-works-admin-portal` is a leftover and can be deleted.
- Cloudflare Turnstile widget "DHA Works Admin" (Managed) with the hostname `dhaworks-admin-portal.vercel.app`. A new hostname (for example a custom domain) must be added to the widget.
- Still to do in the Supabase dashboard: add `https://dhaworks-admin-portal.vercel.app/**` under Authentication, URL Configuration, Redirect URLs.
- Chrome showed "Dangerous / deceptive site" on the new vercel.app address (Safe Browsing often flags a fresh address with a password box). It is the owner's own site; a custom domain avoids it.

## Reopen a rejected applicant (15 Nov, migration 0054)

A rejected worker or resident can be given another chance. On the review page of a rejected application the card "Let them apply again" asks for a note (3 to 500 characters, the applicant sees it) and a fresh code, then calls `admin_reopen_rejected(p_profile, p_reason)`: the status goes back to `needs_changes` (the state both apps already handle: the person sees the note, fixes details and documents, sends the application again, and it waits as `pending`). Nothing is deleted; documents, references and earlier decisions stay. It refuses a suspended account, staff acting on themselves, and any status other than `rejected`. It writes an audit row `verification_reopened`, a `verification_decisions` row (`ask_for_changes`) and the usual `verification_decided` notice. pgTAP: `supabase/tests/admin_reopen_rejected.test.sql` (21 checks).

## Clear all (18 Nov)

The list screens Jobs, Worker and Resident verification, Users, Reports, Reviews and Helpline end with a "Clear all" bar (`ClearAllBar` in `src/components/ListBits.tsx`). It appears only when a search or filter is on, names what is on ("Filtered by: ..."), and links back to the plain list; the current tab stays (verification tab, Workers/Residents, Open/Resolved/All). It changes the view only and never deletes data. The search box and the filter dropdowns are keyed on the current value so they show empty after clearing. The Helpline "Log a call" form has a "Clear form" button that empties a half-filled call without saving it. Not on the dashboard, cancellation requests, settings, detail pages or sign-in (no filters there, or a clear button would risk wiping saved settings or be mistaken for a decision).

## Vercel region (18 Nov)

`vercel.json` pins the server functions to `dub1` (Dublin), next to the Supabase DEV project (eu-west-1). Vercel defaulted to `iad1` (Washington), so every database call crossed the Atlantic and tab changes felt slow. A future production Supabase project should be in the same region as the Vercel functions (change `regions` if it is not in Europe). Check with the `X-Vercel-Id` response header: `<edge>::<function region>::...`.

## Dashboard v2 (19 Nov, migration 0063)

Owner content requirements (18 Nov). `admin_dashboard(p_range)` replaces `admin_dashboard()`; `p_range` is `today` (since midnight Karachi time, the default), `7d`, `30d` or `90d`; anything else is refused. The period pills on the dashboard change only the period figures and the activity list; waiting counts, open reports, jobs by stage and the needs-attention list are always the current state.

- **Cards:** workers and residents to review (oldest waiting), open reports (unsafe and poor-work chips), jobs posted today or in the period (with jobs in progress now).
- **Needs attention** (at most 15, total shown in the heading): priority first, then oldest. Urgent = unsafe reports; high = poor-work reports and **suspended workers who still hold a booked or running job**; normal = other open reports, stuck jobs, cancellation requests; low = applications. Each row: reference, title, job and people, status, priority, how long ago; it opens the record.
- **Jobs by stage:** eight stages (open, scheduled, in progress, completed, cash collected, disputed, cancelled, expired). Each opens the Jobs list with the same jobs: grouped stages use the new `admin_jobs_list` argument `p_stage` (`open` = open/interested/quoted, `scheduled` = accepted/scheduled, `cash_collected` = cash_collected/reviewed), the others the exact status. The Jobs page reads `?stage=`, its Scheduled and Cash collected pills now use it (their counts were already grouped), and it has an Expired pill.
- **Recent activity** (at most 20, newest first, within the period): registrations, verification decisions, jobs posted / quote accepted / completed / cancelled (resident or staff) / cancellation declined, reports filed and resolved, account suspensions and reactivations. Period summary line: new workers, new residents, jobs posted, jobs completed, reports filed, reports resolved. Names and record codes only, never a phone number or CNIC.
- Quick-access tiles were left out on purpose (owner choice): the sidebar already links every area with its waiting count.
- Tests: `supabase/tests/admin_dashboard.test.sql` (periods, ordering, suspended worker with a job, activity, stage filter, wrong callers); unit tests in `features/dashboard/dashboard.test.ts`. Deploy order: `supabase db push` first, then the portal (the new portal calls `p_range` and `p_stage`; the old portal keeps working on the new database).

## Dashboard v3 (4 Dec, migration 0094; applied on DEV and live on the portal, 4 Dec)

Owner request 4 Dec (items 1 to 3 of the dashboard blueprint). `admin_dashboard(p_range)` keeps its signature and every old key and gains two keys and one attention kind. Read-only; no table, rule or grant changes.

- **Overdue visits in Needs attention** (kind `overdue`, normal priority, red "Overdue" chip, opens the job): a job with status `scheduled` whose agreed start was more than 2 hours ago (the 0088 rule, the same as both apps' Overdue chip; the 2 hours are not a setting). Completed, cancelled, expired, in-progress, open and no-start-time jobs are never overdue. A visit is left out when it already shows up another way, so one problem is not listed twice: a pending cancellation request, an open report (the customer's "Worker did not come"), or already listed as stuck (24 hours). Waiting time starts when it became overdue (agreed time + 2 hours). One definition, `private.overdue_visits()`, serves the rows, `attention_total` and the Today count.
- **Today's operations** (`today_ops`, Karachi calendar day, never changed by the period pills): scheduled today (status scheduled, agreed start today), in progress now, completed today (distinct jobs with a `completed` event today), overdue visits, and **Upcoming schedule** (next 8 scheduled visits from now, earliest first: code, category, worker, resident, start, status; opens the job; names only, no phone number; "Showing the next 8 of N" below).
- **DHA fees** (`fees`, whole rupees, from `worker_dues` and `dues_payments` only; `private.dashboard_fees()`): Collected (confirmed payments incl. office cash, with today and this month by the Karachi day of the decision), Outstanding (still owed and nothing sent yet), Awaiting confirmation (pending payments, capped at what that worker still owes) and Waived. The parts do not overlap: generated - waived = (collected - credit) + awaiting + outstanding; credit (a payment above what was owed) is shown as a note. **Cash a worker collects from a resident (`cash_records`) is never read**, and the card says so. Links to the Dues page.
- Performance: partial index `jobs_scheduled_start_idx` on scheduled visits. Security: both helpers are private (no app role can run them); the dashboard is still verified-admin only.
- Tests: `supabase/tests/admin_dashboard_v3.test.sql` (wrong callers, overdue edge cases, Karachi midnight edges, upcoming list, fee numbers and the identity, cash separation, no double counting after a confirmation); `features/dashboard/dashboard.test.ts`. Deploy order when approved: `supabase db push` first, then the portal (an older portal ignores the new keys).

## Settings v2 (19 Nov, migration 0064)

Owner request 19 Nov ("professional Settings page", with "dont make it messy"). Release 1 contains only controls that really change behavior, or live read-only views of data that exists. Layout: a left list of sections in four groups (Platform, Rules, People and security, Records and system) plus a red Danger zone, one section on screen at a time, a search box that narrows the list by words in each section (`matchSections` in `features/settings/rules.ts`); on a phone the list becomes wrapped buttons. Pages: `?tab=<section>`.

- **Editable rules** (`RulesForm`, `admin_rules_get` / `admin_rules_save`): jobs (open-job expiry 24 h, reminder 20 h, photos per job 6, three stuck-job hours 24 / 48 / 48) and workers (Top rated: 10 completed jobs, rating 4.5). These are the existing `app_settings` keys the database already reads, so a change takes effect at once (the expiry also applies to jobs that are open now). Each rule shows meaning, default, allowed range and who last changed it; a changed box is marked, one Save bar appears with "Unsaved changes", Discard and Save; "Reset to default" only fills the box. The database validates every value (range, whole number or one decimal, reminder earlier than expiry, no unknown or missing keys) and writes one `rules_saved` audit row with only the changed values (old and new); saving the same values writes nothing. The list of rules, defaults and limits is `private.rule_registry()`.
- **Kept as before:** Service categories, Areas, Helpline and windows (number, show in apps, report and review windows via `admin_save_settings`), Admin accounts (invite, cancel invite, remove). Admin accounts now also show last sign-in, active sessions, last seen and the IP of the latest session (`admin_staff_activity`, from `auth.users` and `auth.sessions`).
- **Audit log** (`admin_audit_list`, read-only): newest first, filters by admin, action and dates (Karachi days), paged 25, with plain action names and the changed values for rule and helpline saves. It includes sign-in and code events, so it also serves as login history. The audit table has no IP column: the IP is only on the session (Admin accounts).
- **System status** (`admin_system_status` plus live checks from the portal server): database reachable and its answer time, Supabase Auth health, the `admin-2fa` and `send-push` functions answering (it does not send a mail or a push), Turnstile keys present (never shown), push backlog of the last 24 hours and last send, database size, storage per bucket, and the last run of each `dw-*` scheduled job. Twilio, WhatsApp and backups cannot be read from the portal and say so.
- **Security** is a read-only description of today's sign-in (password, Turnstile, emailed code with its limits, signed in for 2 days, new passwords 12+ characters, audit). Password policy and attempt limits live in Supabase Auth, not here.
- **Danger zone:** "Sign out every other admin session" (`admin_signout_other_admins('SIGN OUT')`): ends all other admin sessions on every device, this one stays, audited with the count; the other admins sign in again with a new code.
- **Decisions kept (owner, 19 Nov):** staff roles (Super Admin, Verification Officer, ...) are not built (one admin role); anything the apps do not read yet is Phase 2 (maintenance mode, disabling registrations, app versions and force update, announcements, feature flags, store links, notification channels and templates, general platform name and logo). The 30-minute idle timeout and step-up code stay off (owner, 14 and 18 Nov); the Security page describes the current behavior. A verified session lasts until sign-out (owner rule, reaffirmed 5 Dec 2026; 0097 removes the 12-hour limit of 0095).
- Tests: `supabase/tests/admin_settings_v2.test.sql` (71 checks: wrong callers, defaults, every refusal, audit contents, that the database reads the new values, audit filters and paging, sign-out, status) and `features/settings/settings.test.ts` (12). Deploy order: `supabase db push` first, then the portal.

## Forgot password (20 Nov, migration 0068)

Owner request 19 Nov. Flow: **Forgot password?** on the sign-in page, the email, a six-digit code emailed to that address, the code and a new password (12 to 72 characters), back to sign-in. **The first password sign-in after a reset does not ask for the emailed sign-in code** (0069, 20 Nov, owner request): see the end of this section. Pages: `/signin/forgot` and `/signin/reset` (the email travels in an HttpOnly cookie `dha_reset_email`, 15 minutes, never in the address).

- **Owner decisions:** no approval by another admin, no email to the other admins, no waiting period, no authenticator app. If the email is not an active admin the page says so plainly ("This email is not registered as an admin account"); the bot check and the limits below keep guessing slow. A line goes to the audit log for each step (`admin_reset_requested`, `admin_reset_code_wrong`, `admin_reset_locked`, `admin_password_reset`; never the code or the password).
- **Edge Function `admin-password-reset`** (`verify_jwt = false`, the person is not signed in): verifies the Cloudflare Turnstile token itself (secret `TURNSTILE_SECRET_KEY`, also needed as a function secret; without it a hosted project refuses every request), calls `admin_reset_issue` and mails the code through Brevo like `admin-2fa` (same secrets `ADMIN_MAIL_API_KEY`, `ADMIN_MAIL_FROM`). The code goes only to the address stored on the account. `confirm` needs no Turnstile: the code is the proof.
- **Database:** `admin_reset_issue(email)` and `admin_reset_confirm(email, code, password)` (service role only), table `admin_reset_challenges` (RLS, no grants). Six digits, stored as a salted hash, valid 10 minutes, 5 wrong tries per code, 10 an hour across codes, one code a minute and five an hour per account, one open code at a time. A reset sets a bcrypt hash from inside the database (no service key in the portal), **ends every session of that admin** and closes open sign-in codes.
- **Two holes closed (found by testing 19 Nov):** (1) Supabase's own recovery (`POST /auth/v1/recover` with only the public key, then the emailed link) could set a new password for an admin: a trigger on `auth.users` now refuses any admin password change except inside `admin_reset_confirm` (the database owner in the SQL editor, session user postgres or supabase_admin, is the break-glass). The recovery email is still sent by Supabase and its link still gives a session, but that session cannot change the password and cannot get an admin code. (2) `admin_issue_challenge` now refuses a session that was not created with the password (`auth.mfa_amr_claims`: recovery, magic link and one-time-code sessions are refused), because the admin code goes to the same inbox.
- **Known and accepted (owner):** the reset code and the sign-in code go to the same inbox, so a stolen mailbox plus a reset takes over the account; the guide `DHA Works admin account safety guide` (Google Doc) asks every admin to turn on 2-Step Verification for their email.
- **Tests:** `supabase/tests/admin_password_reset.test.sql` (grants, odd emails, limits, lock, expiry, replay, weak passwords, what a reset ends, the trigger, the password-session rule; two older tests got a helper trigger that records their fake sessions as password sessions), `supabase/functions/admin-password-reset/handler_test.ts` (deno, with `mail_test.ts`), `features/auth/reset.test.ts`, and the attack drill `scripts/challenge-admin-reset-local.cjs` (recovery and magic-link takeover attempts, direct calls, brute force, replay, races; local stack only). Deploy order: `supabase db push`, then `supabase functions deploy admin-password-reset` and the secret `TURNSTILE_SECRET_KEY`, then the portal.

**First sign-in after a reset (migration 0069, 20 Nov).** Completing a reset proves the mailbox, so `admin_reset_confirm` leaves one marker (`admin_reset_signins`, 10 minutes). Right after the password sign-in the portal calls `admin_verify_after_reset()`: if the caller is that active admin, the session started with the password (`auth.mfa_amr_claims`), is not verified yet and the marker is valid, the session becomes verified without a code (audit `admin_signed_in_after_reset`) and the marker is used up. Otherwise the emailed code is asked as before. A new reset request deletes an old marker. Accepted tradeoff: anyone who learns the new password within those 10 minutes also skips the code once. Tests: `supabase/tests/admin_reset_skip_code.test.sql`, drill part D in `scripts/challenge-admin-reset-local.cjs`.

## Testing without Docker: the hosted test project (20 Nov)

The live portal already runs on hosted DEV; Docker was only for local tests. Since 20 Nov the database tests and the reset attack drill also run on a **separate hosted test project** (free, fake data only, ref `bqjzzjhwcxvomcabpyfm`, Ireland, same as DEV). It is linked in its own folder, `C:/Users/Abdullah Ali/dha-works-testdb` (outside the repo, `TESTDB_DIR` overrides it), so this repo's own link (DEV, `xiozwoocisesgmegewww`) is never changed. Both scripts refuse to run if that folder is not linked to a project other than DEV.

- **Database tests:** `node scripts/test-db-hosted.cjs [--push] [--only name] [--list]`. `--push` copies `supabase/migrations` into the test folder and pushes them to the test project first (do this after adding a migration). Each test file runs as one SQL request through `supabase db query --linked` and never commits. The hosted pgTAP keeps only a failure count, so a failing file is narrowed to the first failing assertion line by bisection. Network hiccups are retried. All 47 files pass (20 Nov), about 7 seconds per file.
- **Attack drills (all three run on the test project, 20 Nov):** `node scripts/challenge-admin-reset-local.cjs --hosted` (71 checks incl. Part C against the deployed functions), `node scripts/challenge-admin-session-local.cjs --hosted` (46 checks; the "stranger" is created already confirmed because a hosted project asks sign-ups to confirm their email) and `node scripts/challenge-busy-worker-local.cjs --hosted` (71 checks; it seeds the lab itself). Run `node scripts/test-db-hosted.cjs --reset --no-tests` before each (drills leave fake data; the busy-worker lab needs a clean project). `--reset` is my own wipe-and-migrate because `supabase db reset --linked` fails half way on a hosted project; it also restores the owner-only default grants of a fresh public schema. Keys are read in memory with `supabase projects api-keys` and never printed. Instead of reading a mailbox it makes the recovery link and the one-time code with the admin API (`generate_link`), which equals what an attacker with the inbox would get. The hosted project sends 8-digit one-time codes (local: 6).
- **Hosted Part C:** the functions `admin-password-reset` and `admin-2fa` are deployed on the test project (`supabase functions deploy <fn> --project-ref bqjzzjhwcxvomcabpyfm`, never changing the repo link) with Cloudflare's public always-pass TEST secret and no mail secrets, so a code request must fail closed (`mail_failed`); the drill takes the confirm-step code straight from the database. **Only the worker app's local stack still needs Docker.** The test project is never to be used for real data.
- **Do not** point a drill at DEV: drills commit changes (passwords, sessions, fake users) and the database tests expect empty tables.

## Worker requests and profile pictures (19 to 20 Nov 2026)

- **Worker requests** (`/requests`, sidebar under Operations with the open count; `src/features/requests/*`, migration 0067): tabs All, Messages, Documents, Name and number changes. Staff reply to support messages, approve or reject replacement documents (signed links to the files), and mark name or number changes "reviewed". From 7 Dec 2026 a name or number change shows the chip **Changed** (green) while open and **Reviewed** (grey) after that, because the change is already in force when the card appears (the number was proved with a code, the name is saved at once); messages, documents and closures keep Waiting, Done, Approved, Rejected, Withdrawn (`statusChip()` in `features/requests/parse.ts`). Uses `admin_requests_list`, `admin_requests_counts`, `admin_request_reply`, `admin_request_decide`, `admin_request_ack`. Staff get no push or email for new requests, only the badge.
- **Pictures:** `/avatar?p=<path>` serves worker and customer pictures (see DECISIONS 20 Nov). Not browser-tested yet.
- Both changes are in the monorepo and the standalone portal repo (`8069e04`, `29439b5`). Another Claude session ("admin-dashboard-content-upgrade") also edits the portal and shares the database: check `git log` and message it before touching shared files, and take migration numbers from the latest on `dev` (0069 was its; mine next is 0070 or later).

## Search everything, activity list, server-only and CI (20 to 21 Nov 2026)

- **One search for everything:** the search box in the sidebar of every page opens `/search` (`src/app/(portal)/search/page.tsx`, rules in `src/features/search/rules.ts`). It reads through the same `admin_*_list` functions as the list screens (so who may search, and what they see, are exactly as there) and shows **workers, residents, jobs and reports, five of each**, with "See all N" linking to the full list with the search kept (reports use the "all" tab so resolved cases are found). Two characters at least; the text is trimmed, capped at 80 characters and stripped of control characters. Unapproved applicants are not searched.
- **Search box look:** no inner gold box (the focus ring is on the pill) and no browser history dropdown (commit `da1fc4d`).
- **Dashboard activity:** the recent-activity list shows 12 rows, then a **Show more** button (`b40be69`). The database function returns at most 20 rows, so Show more stops there.
- **`server-only` guard (21 Nov, `08f21c8`):** `src/lib/auth.ts` and `src/lib/supabase/server.ts` start with `import 'server-only'` (dependency `server-only` 0.0.1), so a client component that imports the guards or the Supabase server client fails the build. Checked the same day: the built client bundle holds no secret (`TURNSTILE_SECRET_KEY`, service role, mail key); only the Supabase URL, the anon key and the Turnstile site key are public by design; no `.env` file is tracked. Every portal view, the `/avatar` route and `/confirm` call `requireAdmin()` themselves, besides the portal layout. **This change is in the monorepo only; copy the four files and the lockfile to the standalone repository to ship it.**
- **CI:** GitHub Actions are pinned to commit SHAs, and the standalone workflow checks the SHA256 of the gitleaks download (`3ea7ab5` in the monorepo, `1e261b9` in the standalone repository). On 21 Nov all three jobs (typecheck, lint, test and build; dependency audit; secret scan) passed and Vercel reported the deployment as completed.
- **Rate limits today:** per account in the database only (see DECISIONS.md 21 Nov); no per-IP limit. Suggested: a Vercel firewall rule on `/signin*`.
- **Step-up screen removed (17 Dec, owner "okay do" after the auth review):** the `/confirm` page, `stepUpResendAction` / `stepUpVerifyAction` and `lib/stepup.ts` are deleted (nothing reached them since 0060). `refusal()` in `lib/action.ts` is now synchronous and never redirects. The database side stays (`private.admin_fresh()` and the `admin_step_up` pgTAP file prove no function ever asks for a new code). `quickSearchAction` now calls `requireAdmin()`; the sidebar `navCountsAction` is the one deliberate exception (it must never redirect; the database refuses non-admins). `scripts/admin-routes.test.mjs` now fails if any feature action (except `navCountsAction` and `acceptInviteAction`) lacks `requireAdmin()`, or if the step-up screen comes back.
- **Forgot password:** the function secret `TURNSTILE_SECRET_KEY` for `admin-password-reset` was set on DEV on 21 Nov. Not yet tried from the live page (it emails a real code).
- **Tests:** admin 119 (`npm run admin:test`); typecheck, lint, audit (0 vulnerabilities) and build clean on 21 Nov.


## Dues (22 Nov 2026, migration 0071)

- **Dues page (/dues, sidebar Dues with a badge = payments waiting + overdue workers):** tiles (outstanding, overdue, payments to check, collected this month), the queue of payments to check (Confirm with the amount that arrived, or Reject with a reason), tabs Owing / Overdue / Payments waiting / Suspended / All with search, and where workers pay. Code: src/features/dues/ (DuesView, parse, actions).
- **Worker profile, Dues tab (/users/<id>?tab=dues):** what they owe, overdue, paid and next due; every due per job (fee, paid, left, added, due, status, Waive with a reason); every payment (method, transaction ID, who checked it and when; Confirm / Reject while waiting); Record a payment (for example cash at the office; counts at once); Warn the worker. Suspend and Reactivate stay in the Account box on the right (manual).
- **Settings > DHA fee and dues:** the fee percent (one decimal), the minimum fee, the days to pay, and the payment details workers see. Every change is audited.
- **Tests:** admin 127; database supabase/tests/dues.test.sql.


**Payment screenshots (22 Nov, migration 0073):** the Dues page queue and the worker’s Dues tab show the screenshot the worker attached (a small picture that opens full size; a private link valid for 5 minutes, only for paths of the exact shape worker id / dues / file). Recording a payment offers the new methods. Tests: admin 130.


**Settings > DHA fee and dues, accounts (22 Nov, migration 0075):** the saved accounts are listed with a Remove button each, and one short Add an account form (how workers pay, account title, number, optional bank name) adds the next, up to six (parse.ts payAccountsFromForm, actions addPayAccountAction and removePayAccountAction, which replace the list through the 0075 function); the old free text is now "Extra note (optional)". Tests: admin 132.

**Worker profile, DHA dues card and tidy-ups (22 Nov):** every worker profile shows a "DHA dues" card above the tabs (features/dues/WorkerDuesCard.tsx, counts from workerDueCounts in parse.ts): Dues paid, Dues left to pay (red when overdue), Payments pending, All dues, and a "See all dues" link; it is hidden on the Dues tab itself. In the pending-payments queue the Confirm and Reject buttons sit level on one baseline (features/dues/ConfirmRejectRow.tsx, a client component); the reject reason form opens below. Waive and Record office cash were tried live by the owner. Tests: admin 133. The same files are in the standalone repository (main f04f81c, Vercel).

## Dues: the screenshot check (24 Nov 2026, migration 0080)

Each payment to check (Dues page) shows the screenshot beside a **badge** and a table with what the worker typed next to what the screenshot shows (amount, transaction ID, sent to, status, date, paid with), each line marked Matches, Different or Not read, plus the reasons in plain words. The worker profile's Payments table shows the badge under the thumbnail and opens the same table. A pill row filters the queue: All, Screenshot matches, Needs a closer look (which includes payments not checked yet). Red means a mismatch to look at first (amount, transaction ID, reused ID or picture, unknown receiver, failed status, future date); yellow means something could not be confirmed (including a part payment). **Staff still decide.** Files: `features/dues/screenCheck.ts` (+ test), `CheckPanel.tsx`, `parse.ts`, `DuesView.tsx`, `WorkerDuesPanel.tsx`, in both the monorepo and the standalone portal repository.


## Dues: what staff see per worker, and the screenshot check (24 to 26 Nov 2026)

- **Worker profile, Dues tab:** four cards (Owes DHA = left to pay, Overdue, Paid so far, Next due); from 26 Nov a line **"Last payment"** (the last confirmed payment: amount, date, who confirmed it) and **"Latest screenshot sent"** (date and whether it is waiting, confirmed or rejected), built from `lastPayments()` in `features/dues/parse.ts` (test in `dues.test.ts`); the table "Dues per job" (fee, paid, left, added, due, status, Waive); the table "Payments" (when sent, amount, how, transaction ID, the screenshot link, status, who confirmed and when); Record a payment (office cash); Warn the worker. The Dues page lists every worker with Owes, Overdue, Next due, Waiting, Paid so far and Account, and the queue of payments waiting to be checked with Confirm and Reject.
- **Screenshot date:** the portal shows when the screenshot was SENT. The date printed inside the picture is read only by the reader, which is OFF; staff open the picture and look.
- **Automatic screenshot check (migration 0080):** `CheckPanel.tsx`, `screenCheck.ts` (+ test) and the filter All / Screenshot matches / Needs a closer look exist in the monorepo `apps/admin`. In the standalone repository (the one Vercel deploys) they are only in **pull request #1, NOT merged**, so the live portal shows no badge. While the reader is off every payment would say "Not checked yet", so Shariq's decision (26 Nov: reader off, DHA approves by hand) means PR #1 should wait.
- **Standalone pull request #2** (26 Nov, NOT merged, independent of #1): the "Last payment" line above. Merging either PR deploys to Vercel and needs the owner's OK.
- Tests: admin 150 in the monorepo, 134 in the standalone repository.

## 29 to 30 Nov 2026: booking-time flow, editable job rules, Review column, job visit line

- **Settings -> Jobs and booking now lists nine editable rules** (migrations 0086 and 0088 added `time_request_max_rounds`, `busy_estimate_window_hours`, `visit_auto_close_days`; `RULE_HELP` in `features/settings/rules.ts`, cards in `SettingsView.tsx`). `admin_rules_get/save` need every rule of a section, so a new rule must be added to `private.rule_registry()` AND the pgTAP counts. Arrival hours (8 to 21) and the 6-hour window width stay fixed because both apps hardcode them. The "Quotes" and "Arrival time" cards are text and now describe the new flow.
- **Reviews:** the Review (text) column is hidden (`SHOW_REVIEW_TEXT = false` in `features/reviews/ReviewsTable.tsx`; a Hidden chip sits under the rating). The customer app keeps its comment box until Shariq decides; flip the constant to bring the column back.
- **Job page:** the visit shows only the START (`date, start`); the stored end is a hidden placeholder (start + 1 hour) and is never printed. A job with only a day reads "(the worker proposes the time)". A job closed by the auto-close rule shows as expired with a `closed_no_visit` event.
- **Two copies:** the standalone repo (Vercel builds its `main`) was at `11d8462` on 30 Nov and intentionally lacks the dues screenshot-check files (`CheckPanel.tsx`, `screenCheck.ts`, edits to the dues pages): the reader is OFF.
- **Settings search box removed (30 Nov, owner request):** the "Search settings" input above the section list is gone (`features/settings/SettingsNav.tsx`); `matchSections` stays in `rules.ts` with its tests. Monorepo only until the standalone portal is pushed.
- **Audit:** see docs/ADMIN-QA.md, "30 Nov 2026 audit". Finding people: name, phone or CNIC in the Workers and Residents search boxes; jobs by DW-xxxx code; the global `/search` page still exists (sidebar link removed 27 Nov). Since 1 Dec every worker and resident also has a readable code (`W-2001`, `R-2001`, migration 0089); the people search finds a person by it (OPEN-QUESTIONS 34, DECISIONS 1 Dec). There is no `DW-W-0001` format.

## Account closures and "Closed by worker" (1 Dec 2026, migration 0090)

- **Worker requests > Account closures:** each waiting request shows what blocks it (active jobs, dues owed, payments waiting) and the open reports (for review; they do not block), with Close the account (optional note) and Decline (reason). While anything blocks it, the Close button is replaced by what to settle first. Decided requests show Account closed, Declined or Withdrawn.
- **Users:** a worker who asked to close shows "Closed by worker" (grey) in the list and on the person page, apart from a disciplinary "Suspended" (red); the list has a "Closed by worker" filter and the page offers "Reopen account".

## Reactivation clears suspension flags; Overdue badge and visit time on the job page (5 Dec 2026, migrations 0104 and 0105)

Applied on DEV, committed and pushed on 5 to 6 Dec 2026 on the owner's instruction ("commit + push everything and do all the migrations"): monorepo `dev` `e5d0f83` (code) and `838ff67` (docs); standalone portal `main` `11099a8` (the other session's date filters) and `f15d9c9` (job page), deployed on Vercel. Checked live in the owner's signed-in Chrome: the dashboard shows Yesterday, This month, Last month and Custom, and DW-2806 shows "Overdue by 1 day" with the Visit time card. Owner-approved direction, 5 Dec 2026.

**0104 `20261205180000_reactivation_clears_suspension_flags.sql`**
- Suspending a worker flags their scheduled and in-progress jobs (`jobs.under_review_reason = 'worker_suspended'`, unchanged). Until now the flags stayed after the worker was reactivated and staff pressed Resume on each job. Now both ways of ending a suspension clear them in the same transaction: the Reactivate button (`admin_set_account_status`) and the automatic end of a timed suspension (`private.lift_expired_suspensions`, cron `dw-lift-suspensions`).
- What is cleared (`private.clear_worker_suspension_flags(worker, actor)`, not callable by app roles): only the reason `worker_suspended`, only on jobs in `scheduled` or `in_progress` whose ACCEPTED quote belongs to that worker. Kept as they are: every `report_*` flag, a job with an open report (status new or in_review), cancelled and every other closed job, another worker's job, and every job of a worker who is still suspended.
- Audit and events: each released job gets a `review_cleared` job event (reason `worker_reactivated`; actor = the admin, or empty for the automatic sweep) and an audit row `review_cleared`; the `account_reactivated` audit row carries `new_data.jobs_cleared` = the list of job codes (an empty list for a resident or when nothing qualified). Resume (`admin_job_resume`, note required) is unchanged and still the way to release a job flagged for another reason.
- Not changed: signatures and grants of both functions, the suspension itself, who may reactivate (code-verified admin only; a password-only admin, worker, resident and anon are refused), the notice the worker gets.
- Tests: pgTAP `admin_reactivation_flags.test.sql` (a data set with a job of every kind, both reactivation paths, wrong callers, suspend-again, resident, audit and events; proved able to fail with a deliberately broken helper, 12 failures); `admin_operations.test.sql` was updated (it used to expect that Resume was needed after a reactivation; it now checks that the reactivation clears the flag and that Resume still works for a `report_unsafe` flag).

**0105 `20261205190000_admin_job_schedule.sql`**
- New read-only staff function `public.admin_job_schedule(p_job)` (code-verified admin only; anon has no execute; a draft or unknown job gives "no such job"). It returns `requested` (preferred day, optional window, urgency), `agreed` (scheduled start and end), `overdue` (null, or since and minutes) and `quotes` (one per quote, accepted first: worker name, state, the time first proposed from the `quote_sent` event, the time on the quote now, and every request for another time with round, asked window, answer pending/accepted/countered/declined, the time settled on, and when asked and answered).
- Overdue is a plain time check: the job is `scheduled` and its agreed start was more than 2 hours ago, the same 2-hour rule as `private.overdue_visits()`, both apps and the dashboard. Unlike the dashboard list it does not hide a job that is also stuck or has a pending cancellation or open report (the job page shows those anyway). It is not stored and is not a status. No phone number or other private field is returned.
- Portal (job page, `features/jobs`): an "Overdue by N hours/days" chip in the header (counted from the agreed start, like the worker app), a note under the header, and a "Visit time" card: what the customer asked for, the agreed visit, then per quote the first proposed time, the time now, and each request with the worker's answer. The Jobs list does NOT get a badge (not part of the approval). Standalone portal: same files patched (not copied).
- Tests: pgTAP `admin_job_schedule.test.sql` (wrong callers, a job whose time was changed, a declined request, jobs 3 hours and 90 minutes late, stuck and cancelled jobs, no phone numbers; proved able to fail with a weakened function); admin `schedule.test.ts` (parse, wording).
- `packages/supabase/database.types.ts` (and the standalone `vendor/supabase/database.types.ts`) gained one hand-added line for `admin_job_schedule`.

## Analytics (9 Dec 2026, migrations 0111, 0112 and 0114)

Full specification, definitions, period table, performance baseline, pgTAP plan, release checklist and rollback:
**docs/ANALYTICS.md** (it wins over this summary). Sidebar entry "Analytics" under Dashboard (icon `chart`).

- **Pages:** `(portal)/analytics/page.tsx` (tabs Overview, Jobs, Money, Quality, Workers, Residents, Staff workload; period
  pills and a Custom date form; a yellow "Development data" banner when the portal reads the DEV project ref),
  `analytics/monthly/page.tsx` (printable month against the month before, `PrintButton` client component, print rules
  at the end of `admin.css`), `analytics/export/route.ts` (GET, `requireAdmin`, CSV with a BOM and CRLF, error 54000
  redirects to `/analytics?e=limit`).
- **Code:** `features/analytics/rules.ts` (periods, custom range check, months, change text, durations, CSV cell guard,
  `niceAxis`), `parse.ts` (safe JSON reading), `components/Charts.tsx` (server SVG `TrendChart`, `BarRows`; one axis,
  legend, end labels, hover titles, "Show as a table"), `components/AnalyticsBits.tsx` (`Tile`, `Panel`, `Tiles`,
  `DevBanner`). Tests: `features/analytics/analytics.test.ts`.
- **Rules kept in code:** export links are plain `<a download>` links, never Next `<Link>` (a prefetch would spend
  the hourly export limit and write audit rows; a unit test fails otherwise). The CSV header follows the `columns`
  list the database returns (0114). Numbers come only from the database functions; the portal never computes a metric.
- **Database:** `admin_analytics`, `admin_analytics_monthly` and `admin_analytics_export` are SECURITY DEFINER,
  `is_admin()`-gated (2-day session rule), executable by `authenticated` only; the 16 `private.analytics_*` helpers
  by nobody. 0112 changed the dashboard's "Jobs completed" and "Completed today" to `jobs.completed_at`.
- **Live check 9 Dec:** see docs/ANALYTICS.md status and docs/ADMIN-QA.md (9 Dec section).

## Workers page: verification workflow (9 Dec 2026, migrations 0113 and 0115)

Owner request (a pasted recommendation for the Workers page). On DEV and TEST; monorepo `dev` `012e2c2` and `ce46459`, standalone portal `main` `b7613fb` and `9eead7f` (checked live in the owner's Chrome on 9 Dec: list codes and flags, the review page sections, the duplicate box and the Send back box). `send-push` redeployed on DEV for the visit notice.

- **Tabs:** Pending, Visit HQ, Approved, Rejected (unchanged). Workers can now be sent back with **Request resubmission** (`ask_for_changes`, status `needs_changes`); those workers are listed under a link on Pending (`?tab=needs_changes`), not a fifth tab.
- **List:** W- code under the name; search by name, phone, CNIC or W- code; chips "N documents flagged", "CNIC on another account", "HQ visit <time>"; Approved/Rejected show the decision date instead of Waiting.
- **Review page sections:** Personal information (W- code, phone, masked CNIC, date of birth, registered, account), Professional information (main and other services, experience, areas, availability, description, voice, references), Documents (each with upload time and a check), HQ visit, Internal notes (staff only), Verification history (one timeline: sent, document checks, decisions, visits, with who and when).
- **Document checks (0113):** `admin_verification_review_document(profile, doc, verdict, note)`: Verified, Invalid or Needs a new upload; a note is required for the last two. Every check is kept; a check belongs to the uploaded file, so a new upload shows "New upload since the check".
- **HQ visits (0113, 0115):** `admin_hq_visit_schedule` (schedule or move, now to 60 days ahead; Karachi time in the form) and `admin_hq_visit_record` (came / did not come / cancelled, note required; a walk-in can be recorded without scheduling). Since 0115 the worker gets an `hq_visit_scheduled` notice with the time only (never the staff note), which no notification switch can turn off.
- **Duplicates:** other accounts with the same CNIC or phone are listed (one worker plus one resident account with the same CNIC is allowed by design).
- **Stricter approval (0113):** refused while a mandatory item is missing (same rules as `submit_for_review`), a document is marked Invalid / Needs a new upload, or a scheduled HQ visit is unrecorded. The page shows a "Cannot be approved yet" box.
- **Send back to verification (0115, owner decisions 9 Dec):** `admin_reopen_approved(profile, reason)` moves an APPROVED worker to Visit HQ with a reason the worker sees; refused while the worker has a scheduled or in-progress job or a quote waiting for a customer.
- **Not here on purpose:** suspension, jobs, dues, reports and reviews stay on their own pages.
- **Tests:** pgTAP `admin_verification_workflow`, `admin_reopen_approved` (new), `admin_verification` (fixture gains the mandatory documents).

## New colours (12 and 13 Dec 2026)

The portal uses the same navy, white and sky-blue palette as the worker app. The variables in `src/app/admin.css` kept their names: `--g` `#0B3A73`, `--gd` `#082B57`, `--gold` `#A9CDF6`, `--bg` `#F4F6F9`, `--ink` `#0A1F38`, `--mut` `#3D4E5B`, `--line` `#DBE4EE`.

- Every selected, checked, done and current state is sky blue with dark text: sidebar item, tabs, pills, option cards, checkboxes, switches, timeline, stage bars and dropdown choice.
- The sign-in page has italic text and the design's blue gradient.
- The design-review fixes (`b6c9290`) brought navy data bars, distinct status chip tints, a calmer active sidebar item with a sky marker, a flatter navy sidebar and clearer card edges.
- Layout is unchanged and there is no migration.
- Commits on `dev`: `eaebdc4`, `a7bc858`, `1dccf5e`, `ba5e6a0`, `1832f78`, `2aa4680`, `b6c9290`. The standalone portal `main` is at `46d1b7c` (Vercel).

## Polish and checks (13 to 16 Dec 2026, no migration)

- Sidebar brand "DHA Works / Admin portal" in italics with a divider; Settings uses a **gear** icon (same drawing as the customer app's `DhaIcons.Settings`; the worker app has no Settings icon).
- **Analytics charts:** "Jobs over time" and the other trend charts are **grouped bars** with the exact number on every bar (labels shown on all bars or none), period totals in the legend ("X in this period"), a Total row in the table view and a note on what each series counts (posted by post date, completed by completion date, cancelled by cancel date). The SQL was correct; the old line chart's end labels showed only the last day. Hover shows a navy tooltip card (CSS only). Helpers `chartValue`, `seriesTotals` in `features/analytics/rules.ts`.
- The **"Development data" banner is removed** from Analytics and the printed monthly report (owner, 13 Dec); `isDevData` is gone.
- **Dashboard polish** (owner said yes to all 11 points, theme colours unchanged): stuck reasons in plain words (`stuckReasonText`: "Started, not finished", "Visit time passed, not started", "Cash not recorded"; also on the job page), stuck rows titled "DW-xxxx · job title", priority chip only for High and Urgent, no "Scheduled" chip on upcoming rows, "Nobody waiting" / "No unsafe cases" / "N in progress now" as quiet text, DHA fees with a dot (grey at Rs 0, red only when money is owed), singular counts ("1 job posted"), one line under Needs attention ("5 of 20 shown · Show 10 more · The other 5 are in ..."), navy links, spacing on a 4 px grid. Tests in `features/dashboard/dashboard.test.ts`.
- **Every portal page and view calls `requireAdmin()` itself** (opencode, 15 Dec, verified 16 Dec): a client-side navigation does not re-run the layout, so a suspended admin or one whose 2-day code ran out is now caught on every page. Guard `scripts/admin-routes.test.mjs`; docs/SECURITY.md section 24.
- Commits: monorepo `fde3474`, `f758780`, `3313798`, `cdfdecd`, `80979f5`, `f2776b3`, `4f2f525`; standalone `main` `43608ca`, `9b3061f`, `3a8c642`, `2ffc94d`, `f5565a5` (Vercel). Admin 220 tests (standalone 203).

## 16 Dec 2026: Cancellation requests decided with two buttons (owner)

- No Decision dropdown any more, on the Cancellation requests list and on the job page: two forms side by side, **Cancel job** (red) and **Job carries on**, each with its own required reason (`features/jobs/CancelDecision.tsx`; labels in `cancellationRules.ts`). The server action also needs a reason for both (before, only a decline needed one).
- A waiting request on the list first shows the job (category, phase, agreed price), the customer and the worker (name, phone, profile link), the visit time, then why they want to cancel. Loaded with the read-only `admin_job_detail` per waiting request (at most one page). No migration.
- Guard test in `cancellationRules.test.ts`. On `dev`; the standalone portal (Vercel) needs its own push.

## 16 and 17 Dec 2026: five-task brief and CNIC hardening (migrations 0119 to 0123)

- One overdue rule (0119): the dashboard Overdue tile, `/jobs?stage=overdue` and the job page count the same jobs; Needs attention is meant to list each job once (overdue wins over stuck); in rare cases one can still show twice (known, 23 Dec).
- Jobs table: the whole row opens the job (Ctrl/Cmd or middle click for a new tab), sticky header, codes on one line, no sideways scroll from 1150 px.
- Sign-out ends the session on the server on every device; Settings > Security says: 2 days after the emailed code, then password and a new code; no idle logout.
- Sidebar badges from `admin_nav_counts` (0120): Workers, Residents, Cancellations, Reports (red only for an open unsafe report), Worker requests, Dues (payments to check).
- Quick search (0121): Ctrl+K / Cmd+K only (the sidebar Search button was removed 17 Dec at the owner's request); jobs by code or title, people by name, W-/R- code or phone (03..., +92..., 92...); Enter opens the best match; "All results" opens `/search`.
- Profile pictures come from `admin_avatar_paths` (0122); staff can no longer read other people's `profiles` rows directly (0123).

## 17 Dec 2026: delete-category confirmation and phone width (no migration)

- **Delete category** (Settings > Service categories > Edit or delete) no longer deletes on one click. The red button opens a confirmation dialog (`features/settings/DeleteCategoryButton.tsx`, a native `<dialog>`): it names the category, has Cancel (focused first) and Delete, locks both buttons and Esc while the request runs, and shows a refusal inside the dialog. A success sends the page to `/settings?tab=categories&deleted=<name>` and the list shows "<name> is deleted." (the row and the dialog are gone, so the message could not live in them). The database rules of 0082 are unchanged. Other one-click red buttons (Remove pay account, Cancel invite, Remove staff) still use `ButtonForm`; not changed.
- **Phone width**: every portal page was measured at 390 px (server HTML shown in a 390 px frame inside the signed-in tab; the portal refuses to be framed, so this was done by rendering the page text, not by framing the live page). Before: the menu filled the first screen, the page title was squeezed into a thin column, and 7 pages scrolled sideways (Workers, Residents, Dues, Requests, Helpline log, Analytics, a worker's or resident's page). After: none do. A wide table scrolls inside its own card (`.tw`). The phone rules are the last block of `app/portal.css` (max-width 700 px, desktop untouched); three grids that pages set inline (`split`, `grid4`, `kv`) need `!important` there. Guards: `lib/phoneLayout.test.ts` (phone block present, every `<table>` sits in a `.tw`). Also fixed: the initials of a worker's name on Worker requests (a regex `/s+/` should have been `/\s+/`).
- **Admin sign-in abuse**: investigation only, see `docs/ADMIN-SIGNIN-ABUSE-PROPOSAL.md`. Nothing changed; the owner decides.
- The worker suspension policy is unchanged (day 5 writes the `dues_overdue_5_days` audit row only; no automatic suspension, no late fee).

## 19 Dec 2026: fixes from the full browser check (no migration)

A read-only browser audit of the live portal (every page and tab, 123 pages fetched, about 30 timed) found no console error and no failed request. Fixed in `apps/admin`:

- **Sticky menu on wide screens** (`portal.css`): the menu and Sign out used to scroll out of view on a long page (Analytics is about 1,900 px). Now `.nav` is sticky and full height from 1001 px up, scrolls inside itself when the window is short, and is a little tighter on screens under 960 px tall so Sign out fits without an inner scroll. Checked by injecting the rule into the live page. Narrow layouts unchanged.
- **Document pictures load lazily** (worker, resident, user, request, dues and photo grids): the CNIC and certificate pictures of a person were fetched at full size at once, which made those pages the slowest (2 to 3 s). The signed links still live 5 minutes, so a page left open longer than that may show a broken picture when scrolled to late; reload it.
- **Sidebar links no longer prefetch** (12 background requests per page; each ran the admin check). The `loading.tsx` skeleton covers the first click.
- **Accessibility:** the menu is a labelled `<nav>`, tabs and filter pills carry `aria-current`, the quick-search box has a label, and the loading skeleton no longer overflows a phone.
- Guards in `lib/phoneLayout.test.ts`.

Not changed (need a decision): "Scheduled today" links to all scheduled jobs (a today-only list needs a database filter); the dashboard 30 days is a rolling 30 x 24 hours while Analytics 30 days is 30 Karachi calendar days, so the posted count can differ by one; detail pages keep generic browser titles on purpose (no names in browser history).

## 19 Dec 2026 (second part): Scheduled today list, sign-in code card, confirm dialogs, sign-in ticket (migrations 0127 to 0130)

- **Scheduled today (0127):** the dashboard card opens `/jobs?stage=scheduled_today`, a list of scheduled jobs whose start is inside today's Asia/Karachi day; the card count and the list use the same window. The old "all scheduled" link stays under the upcoming list.
- **30-day labels:** Dashboard period "Last 30 days (rolling)" and Analytics "Last 30 calendar days". Only the labels changed; both calculations are as before.
- **Sign-in codes card (0128):** `admin_signin_code_watch()` (staff only, read only) feeds a dashboard card: wrong codes and locks in the last hour (quiet / notice / alert), 24-hour totals, accounts hit, and up to 10 recent events (time, kind, staff name). No email, phone, IP or code. The dashboard loads it in its own call: if it fails the page shows "could not be loaded" and the rest still works.
- **Confirmation dialogs:** `components/ConfirmAction.tsx` (native dialog; Esc and backdrop ignored while sending; error inside the dialog). Remove pay account (also checks that the number named in the dialog is still the one removed), Cancel invitation, Remove staff (required reason, kept in the audit log; the admin is signed out everywhere because suspension deletes their auth sessions). Success lands on the same tab with a banner chosen from a fixed key (`pay_account_removed`, `invite_cancelled`, `staff_removed`), never from typed text.
- **Sign-in ticket (0129, 0130; OFF):** portal switch `ADMIN_SIGNIN_TICKETS` (server only, empty = old behaviour). When `on`, `signInAction` asks the Edge Function `admin-signin-ticket` for a ticket INSTEAD of checking Turnstile itself (a Turnstile token works once), before it sends the password. Messages never say which check failed. Files: `lib/signinTicket.ts`, `app/signin/actions.ts`. Plan and rollout: docs/ADMIN-SIGNIN-TICKET-PLAN.md.
- **Tests:** admin unit 262; pgTAP `admin_jobs_scheduled_today`, `admin_signin_code_watch`, `admin_destructive_actions` (describes existing behaviour), `admin_signin_tickets`. Checks that read migration files skip when the portal runs outside the monorepo (standalone copy).
- **Standalone portal:** `8fbbd43` carries all of the above; checked live: card, link and count, the Remove staff and Remove pay account dialogs (Cancel only). Cancel invitation not seen live.

## 20 Dec 2026: new 404 page (no migration)

`app/not-found.tsx` (server) with `not-found.module.css` and the client button `components/GoBackButton.tsx`, from the owner's picture: crest and "DHA Works", a big navy "404" with a house in the zero, "We can't find that page", **Go to Home** (to `/dashboard`) and **Go Back** (browser history, or the dashboard when there is none), the "DHA Works • Karachi" footer, sky-blue corner circles. It names nothing and gives no reason. Four detail pages call `notFound()` and all use it. A signed-out visitor to an unknown address is still sent to the sign-in page by the proxy, so only signed-in staff see it. Checked in headless Chrome at 320, 390 and 1280 px (no sideways scroll); typecheck, lint, 262 tests and the build pass. Dev `2755c40`, standalone `b39ce24` (live). Worker app and customer app have the same screen (docs/WORKER-APP.md; customer PR #31).

## 22 Dec 2026: counts open their own list (migration 0135)

- `/jobs?person=<id>` and `/jobs?posted=<period>` (`features/jobs/filters.ts`); periods are the dashboard's keys, custom is `custom:from:to`. Search, status, phase, category and paging keep both; "Posted today" replaces the period. The numbers on the status pills are hidden while a chip is on, because they count every job.
- Dues tab "Payments waiting" = workers (`pending_workers`); the card "Payments to check" and the sidebar badge still count payments.
- Deploy order: database first, then the portal.

## 22 Dec 2026, evening and night: failure screens, crash reports, menu, speed

- **"Not loaded" (`c720fbb`):** a list or count that failed to load no longer says "nothing waiting" or 0. A count loader returns null on an error; a list passes `failed` to `EmptyRow` / `PagerBar` (guard `components/failedLists.test.ts`).
- **Settings > Crash reports and system health (0136):** crashes of both apps from our own table, with the person's code and role, never the phone number. Filters by app and period.
- **System status:** the page opens at once and each check fills in on its own (`dd6b44e`). The emailed-code check can take 2 to 3 seconds when that function was idle. Since 0139 the job history is read from the newest 10,000 runs, plus one lookup for a `dw-*` job that is not among them.
- **Side menu:** only the links scroll. The Sign out bar used to cover the last link, Settings, on a low window (`f32256c`).
- **Reaction to a click (`147e122`, standalone `e2e780f`):** `components/LinkPending.tsx` puts a marker in the clicked link; `app/portal.css` moves the highlight and shows `ContentSkeleton` (Settings) or dims the old list. Crash reports and the audit log have their own `Suspense`. **A new menu, tab, filter or page link needs `<LinkPending />`** (guard in `lib/phoneLayout.test.ts`). `loading.tsx` does not help here: Next.js does not show it when only the search part of the address changes.

## 23 Dec 2026: an unsafe report sent without a call

- The customer app (pull request #35) offers "Alert DHA only" to someone who cannot talk safely. The case page then says "Do not phone the customer first. They may not be able to talk.", the call buttons move from the red box to the Log a call card, and the activity list and the first decision hint no longer ask for a call back. Every other unsafe report still says "Call both people now".
- The report carries no separate mark. `isQuietAlert()` (`features/reports/rules.ts`) finds the sentence the app sends (`unsafe_report_alert_only` in its `strings.xml`). **Rule: change the sentence and the check together.**
- Not decided: what staff should do instead of phoning. The Reports list and the sign-in page still say in general that unsafe cases are called at once.
