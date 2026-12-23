# Admin portal: QA log for the Saturday 14 Nov 2026 handover

> **Update 21 Nov 2026 (read this first):** since migration 0060 (owner decision, 18 Nov) the emailed six-digit code is asked **only at sign-in**. There is no step-up code any more: approving or rejecting an applicant, cancelling a job, changing settings and the other sensitive actions need a **verified session** (password plus the sign-in code), not a new code. Lines below that mention a step-up, a 15 minute freshness limit or the new-code page describe the state of 11 to 15 Nov and are kept as history. The open point "approving does not ask for a fresh code" is therefore decided: it does not, by choice, and the portal still audits every such action. The confirm page (/confirm) exists but is not reached.

Local stack, real browser, fake `[FAKE]` data only. Updated as each pass is done.

## Thursday 12 Nov: local walkthrough

| Area | Result |
|---|---|
| Sign-in: email + password, then a six-digit code emailed by `admin-2fa` (local: printed in the function log in dev-log mode); step-up on Approve | Works locally (15 Nov, API drill and pgTAP). **Not proven on the deployed site: Brevo "Authorised IPs" blocks the email (see ADMIN-PORTAL.md).** |
| All list pages (dashboard, workers, residents, reports, jobs, cancellations, helpline, reviews, users, settings, confirm) | Load, no errors (200). |
| All detail pages (worker, resident, report, job, user), `/accept-invite` | Load, no errors. |
| Worker review: tick checklist, Approve | Works. Banner shown, queue counts update. |
| Document viewer (identity bucket, signed links) | Works when the file exists; a missing file shows "Could not load". Needs real uploads to confirm on hosted DEV. |
| Attack drill (`scripts/challenge-admin-session-local.cjs`, replaced the authenticator drill on 18 Nov) | 46 of 46 pass (18 Nov): password only, self-enrolled authenticator, code guessing and limits, codes bound to one session, expiry, forged tokens, sign-out, email sign-up strangers. |
| `admin:typecheck`, `admin:lint`, `admin:test` (74), `admin:build` | Pass. |

### Bugs found and fixed

1. **Sign-in was refused right after the password step** ("signed out after 30 minutes without activity"). The activity cookie (`dha_active`) lives 30 days and was not cleared on a normal sign-out or an expired session, so the next sign-in read the old time. Fix: `src/proxy.ts` clears the cookie whenever nobody is signed in (`staleActive` in `src/lib/idle.ts`, with a test).
2. **Attack drill failed two checks** because its fake account reused an id from the operations seed. The drill now uses its own id.

## Thursday 12 Nov, late: click-through of the action screens (local, fake data)

| Screen and action | Result |
|---|---|
| Report case: Mark in review (assigns to me) | Works. |
| Report case: Suspend the account (reason required) | Works; case resolved, activity log updated, badge count drops. |
| User page: Reactivate (reason required) | Works; status back to Active. |
| Cancellations: decline with no note | Refused with a clear message. |
| Cancellations: decline with a note | Works; request leaves the waiting list. |
| Helpline log: log a call | Works; list and counts update. |
| Reviews: hide with a reason | Works; marked Hidden, "Hidden 1" filter updates, no longer counts in the average. |
| Settings: add a category | Works; shown at once in the list. |
| Settings: areas tab, helpline tab | Load. |
| Settings: create a staff invite | Works; one-time link shown on screen. |
| Idle logout (30 min) | Fired correctly while I was away. |

### Fixed after the click-through

- **Helpline log table** was wider than its panel (Outcome and "Mark done" cut off): added a compact table style (`.tbl.compact`) and used it for the helpline log and the user page's recent jobs.
- **User page stat card:** text values such as "Suspended" use a smaller size (`.stat b.txt`).
- **Sign-in pages (sign-in, code, accept-invite):** notices and headings sat beside the form instead of above it. `SignInShell` now wraps its content in a column (`.si-col`); the accept-invite heading matches the sign-in heading.

### Also clicked and working

Resident Reject (reason required, button disabled until written); job Replace the worker (job reopens, "No worker yet"); job Cancel (reason required, job closed); send a message to a user; Settings save (time windows; the step-up check passed because the session was 11 min old, under the 15 min limit); accept-invite with a valid token (account created, sent to sign-in with the "account is ready" notice).

### Frontend engineering review (13 Nov)

Checked: code scan of all 51 components, an accessibility pass over 17 routes (page language, titles, headings, labels, button and link names, image alt), console errors on three pages, and the production build.

Fixed:
- **No error page or not-found page:** a crash or a bad link showed the framework default. Added `app/error.tsx` (friendly message, Try again, back to dashboard, short reference, no error details) and `app/not-found.tsx`.
- **Unnamed dropdown:** the "Who did you call?" select (and every select built by `FormKit`) had no accessible name; it now uses its label.
- **Two main headings on the invite page:** the form heading is now a level-2 heading.
- **Keyboard focus and reduced motion:** every link, button and field shows a focus outline; people who ask their system for less motion get none.

Result: language, title, one main heading, no unlabelled fields, no images without alt, no console errors. Typecheck, lint, 74 tests and build pass.

Not verified: layouts narrower than about 1000 px. The portal refuses to be framed (correct security header) and the browser tool cannot resize the viewport, so I could not measure them. The portal is a desktop tool; there are breakpoints at 1240, 1000 and 760 px. Check on a real tablet or a narrow window before launch.

### Independent audit (performance-qa-auditor agent, 13 Nov) and fixes

Verdict: yes with fixes, no critical findings. Production build pages render in about 30 to 90 ms on the local database; no N+1 queries, no `select('*')`, every list is paged. Security checks (headers, nonce CSP, cookies, open redirect, auth on every action, no secrets in the browser) passed.

Fixed (commit `4a720c8` and the form fix below): static assets cached (reload 683 KB to 47 KB), logo 434 KB to 40 KB, unique page titles, badge contrast, Sign out kept on narrow screens, `<main>` landmark and skip link, database trouble shows "try again" instead of "not an admin".

**Forms keep what was typed.** Before: a refused submit, or the trip to the new-code page, left an empty box. Now the shared form (`FormKit`) keeps the text in memory for refusals and in the browser tab (15 minutes) for the new-code trip; the report decision form keeps its choice and reason the same way. Verified in a real browser: duplicate category name refused with the text kept; a stale session sent to the code page and back with both fields restored (settings form and report Suspend form); a successful save clears the form and the draft.

Open, decision needed: approving or rejecting a worker or resident does not ask for a fresh code (`admin_decide_verification`, also hide review, resume job, send message). Approving gives access to residents' details.

Lower priority, not done: every detail-page view writes an audit row (duplicates on reload); no timeout on the portal's own database calls; jobs list search has no trigram index (fine below about 50k jobs).

### 30 Nov 2026 audit (no live sign-in; run against the TEST database)

Requested by the owner ("audit the whole E2E admin portal, hunt bugs"). A live browser walkthrough was impossible because sign-in needs the emailed code, so the checks were done at the code and database level.

- **Found and fixed (1):** the job page printed the visit as "start to end" using the hidden placeholder end (start + 1 hour), which the owner's 29 Nov rule forbids. It now shows `date, start` only; a job with only a day says "(the worker proposes the time)" (`apps/admin/src/features/jobs/JobView.tsx`; monorepo `6faaec9`, standalone `11d8462`).
- **Passed, no findings:** production build (28 pages), typecheck, lint, 151 tests (134 in the standalone repo); all 84 `rpc` calls in `apps/admin/src` match real function names and argument names, none miss a required argument, no `admin_*` function is executable by anon; the 6 direct table or storage reads are all on things an admin can read; no unsafe HTML, no `select('*')`, every mutating action calls `requireAdmin()`, the avatar route validates its path and serves images only, search escapes wildcard characters, all times are Karachi time.
- **Every `admin_*` function (74) run inside a rolled-back transaction** as a verified admin, a password-only admin, a resident and anon: no SQL-level error as a verified admin; signed-out and residents are refused (only `admin_session_status` and `admin_step_up_status` answer "not_admin"); password-only admins can use only the sign-in functions; the 0052 authenticator functions are closed for everybody.
- **Not checked:** real clicks, how pages look, the email, Cloudflare and Vercel settings. Owner checklist: sign in, open Dashboard, Workers, Residents, Jobs, Reports, Dues, Settings and look for error banners; search a worker by name and by phone; change a rule in Settings -> Jobs and booking, save, reload; open a job and read the visit line.
- **Re-run the audit** (scripts in `scripts/audit/`): `function_signatures.sql` dumps every public function and its grants (save the JSON as `sigs.json`, then `node scripts/audit/admin_rpc_signatures.cjs <folder with sigs.json>` from the repo root compares the portal's calls); `admin_functions_smoke.sql` builds a fake admin, resident and worker inside a transaction, calls every `admin_*` function as four kinds of caller and prints only problems. Run both on the TEST project (`supabase db query --linked -f <file>` in `C:/Users/Abdullah Ali/dha-works-testdb`). They live in `scripts/audit/`, outside `supabase/tests`, so the pgTAP runner and CI do not pick them up.

### Still open

1. **Invite email:** creating an invite does not email the person. The one-time link is shown once on screen and the admin has to send it. Decide with Shariq whether the portal should email it (needs the mail provider).
2. **Cash card on a job with no worker:** after "Replace the worker" or a cancel, the card still shows the old agreed amount. Minor.
3. Not clicked: resident Approve and Visit HQ (same screen as Reject and the worker flow), phase switch, a stale-session step-up prompt in the browser (covered by pgTAP and the 11 Nov browser test).

## Still to do (needs the owner, see handover)

- Deploy to Vercel, set env vars (Supabase URL and anon key, Turnstile site key and secret).
- A mail provider key for `admin-2fa` (rotate the exposed Brevo key first); prove a real email arrives.
- First sign-in on hosted DEV with a real admin email; repeat the walkthrough there.
- Confirm documents and voice notes load from real uploads on hosted DEV.

## 20 Nov 2026: Forgot password checks

Database: pgTAP `admin_password_reset` and `admin_reset_skip_code`. Functions: 17 Deno tests. Drill `scripts/challenge-admin-reset-local.cjs --hosted`: 71 checks, all pass (limits, locks, replay, built-in recover and magic links refused, direct password change refused, session kill, bot check, first sign-in after a reset). Live: reset worked on the Vercel site (owner, 20 Nov); Turnstile box checked by clicking forgot and sign-in back and forth.

## 10 and 11 Dec 2026: load test (TEST project, 40,000 fake jobs)

Scripts in `scripts/audit/` (`analytics-load-seed.sql`, `analytics-function-timing.sql`, `analytics-concurrency.cjs`);
full tables in docs/ANALYTICS.md section 10a. Single admin, database time: job page, person page, lists, search and audit
log 1 to 31 ms; Dashboard 183 to 233 ms; Jobs and Dues lists about 255 ms; Analytics 20 ms to 1.2 s after migration 0116
(monthly report 3.4 s before, 0.41 s after). Several admins at once on the smallest free compute: 5 fine, 10 with 3 to 8 s
pauses 10 of 90 pages hit the 8 s statement limit after 0116 (30 of 90 before), 20 overloaded. Not tested: the portal on
Vercel under load (the test calls the database API directly from this PC), and any paid compute size.

## 9 Dec 2026: Analytics live check (Chrome, owner's signed-in session, DEV data)

- All 7 sections x 10 periods (70 pages) answered 200 with no error, NaN, undefined or Infinity.
- Cross-checked against independent SQL on DEV (30 days to 9 Dec): jobs posted 108, completed 25, completion 24/108 =
  22.2%, fees accrued Rs 410 over 8 jobs, collected Rs 360, 2 payments rejected, Rs 50 outstanding. Breakdowns add up
  (categories and phases to 108, cohort outcomes to 108, stars to the review count, report kinds and outcomes, staff
  actions to the total). Monthly report for November = Analytics custom 1 to 30 Nov (125 posted). Dashboard and
  Analytics agree on completed jobs (0112).
- Exports (7 used in the hour): all six kinds download with a BOM, `no-store`, no forbidden column and no formula cell.
  Not tried live: the 11th export in an hour (pgTAP covers it, so the owner was not locked out).
- Bugs found and fixed the same day: free-text `waive_reason` in the dues export (0114), chart axis 0-50 with ticks
  13/25/38 (now whole round steps), chart end labels below the plot.
- Print: simulated at A4 width (print rules applied): sidebar, buttons and month links hidden, table fits, no cell cut.
  The real print dialog is the owner's check.

## 22 Dec 2026: speed and failure checks

Timed in the owner's signed-in Chrome on the live portal:

| Step | Before | After |
|---|---|---|
| Something changes on screen after a click | 260 to 447 ms | 4 to 7 ms |
| System status with its storage numbers | about 0.6 to 0.7 s | 0.6 to 0.8 s (first try 1.4 s) |
| Jobs, Dues, Users, Reports, Workers, Dashboard | not timed | 0.56 to 0.67 s, second visit 0.31 to 0.42 s |

- Real clicks in headless Chrome with 300 ms added to every request: Settings tab, filter and menu link react at once, no console errors.
- All 11 `dw-*` jobs show in System status after 0139 on DEV.
- **Not looked at:** the "Not loaded" screens in the live portal (seen only against a fake failing database), Crash reports with a real crash from a phone.

## 23 Dec 2026: case page of an unsafe report sent without a call

- **Checked:** both kinds of unsafe report on the case page against a fake database (text read, one screenshot); 294 unit tests, types, lint, production build of the standalone copy; four planted mistakes were caught by the tests.
- **Found while checking and fixed:** after the first change the page still had two red call buttons, an activity line and a preselected hint that told staff to call. They now agree with the banner.
- **Live:** standalone `main` `a9dfed1`, deployed on Vercel. **Not seen in a signed-in live portal** (DEV has no such report yet).
- **Still open:** the note above the Reports list and the sign-in page say in general that unsafe reports are called at once.
