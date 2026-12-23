# Test plan: DEV demo readiness (11 Nov 2026)

Goal: prove that the customer app, the worker app and the admin portal work together on the shared DEV backend, then rehearse the demo twice. This is a **DEV demo**, not a real-user pilot (section 9 lists what a pilot still needs). Passing automated tests is necessary but not enough: every item below is also run by hand on real devices.

## 1. Ground rules

- DEV only (`xiozwoocisesgmegewww`). No production project exists.
- **Synthetic data only.** No real CNICs, police certificates, utility bills or real residents' addresses in DEV. Photos used in tests are stock or blurred.
- Separate identities for separate roles: each tester signs in with their own number (never one account switching roles).
- Test codes live in the git-ignored `.env.dev-test-otps` and in the Supabase dashboard. Never paste them in chat or commit them.
- Write down every failure with: screen, steps, expected, actual, time. Fix, then re-run the whole section, not just the failed step.

## 2. Cast (accounts)

| Role | Who | Notes |
| --- | --- | --- |
| Resident 1 | Abdullah (+923000000101) | customer app |
| Resident 2 | Shariq (his own phone; number kept out of the public repo) | customer app, second independent resident |
| Worker A | Abdullah's worker account (owner's phone; number kept out of the public repo) | real phone, push test device |
| Workers B, C, D | Demo Worker Plumber, Electrician, All-rounder (+923000000201 to 203) | created by `supabase/dev/seed_dev_demo_workers.sql`; add their codes in the Supabase dashboard first |
| Admin | one of the 3 admin accounts on DEV | portal, password + emailed code |

Before the run: seed the demo workers, check `supabase db query --linked "select count(*) from public.profiles where role='worker' and verification_status='approved'"` is at least 4, and that every worker covers the phases and trades of the test jobs.

## 3. Pre-flight (30 minutes before every rehearsal)

| # | Check | Pass when |
| --- | --- | --- |
| P1 | `supabase migration list --linked` | local and remote columns match, last = latest migration |
| P2 | DEV project is awake (free tier pauses when idle) | the dashboard opens, a worker sign-in works |
| P3 | Edge Functions `admin-2fa` and `send-push` | `supabase functions list` shows both ACTIVE |
| P4 | Installed worker build is the latest EAS build | version/commit shown in Settings or build page matches |
| P5 | Customer app build points at DEV | sign-in with a test number works |
| P6 | Admin portal URL loads over HTTPS | sign-in page shows, response headers include a nonce CSP |
| P7 | Phones: battery above 50%, notifications allowed, data/wifi on, battery saver off | |
| P8 | Test codes available for every number in section 2 | |

## 4. End-to-end job (the main demo path)

Run once with Resident 1 and Workers A and B competing; keep the log of what each screen showed.

| Step | Actor / app | Action | Expected result |
| --- | --- | --- | --- |
| 1 | Admin | sign in (password, Turnstile check, then the six-digit code from the email) | dashboard loads |
| 2 | Resident (customer) | sign in with phone code | home shows the 8 categories |
| 3 | Resident | post a job: category, title, description, 1 photo, voice note optional, date and time (arrival) or ASAP | job appears in "My jobs" as Open |
| 4 | Workers A, B (worker) | pull to refresh Home; push on A's closed phone | job in feed within 10 s; **push "New Job Available" arrives with the app closed** |
| 5 | Worker A | open the job: no resident name, phone or plot shown | privacy rule holds |
| 6 | Workers A and B | both tap Accept at about the same time with a price | exactly one wins; the other gets a neutral "no longer available" message |
| 7 | Resident | open the quote (view quote): price lines, worker, visit window | quote shows; push "quote received" arrives |
| 8 | Resident | Accept the quote | job becomes Scheduled; worker sees the resident name and phone only now |
| 9 | Worker (winner) | Start job | status In progress; resident sees In progress |
| 10 | Worker | with materials in the quote: open the "Material bill" card, add a photo | card shows "Bill added" |
| 11 | Resident | open view quote again | the bill photo is shown (customer app change, PR in the customer repo) |
| 12 | Worker | Mark complete: without a bill the app refuses (materials above 0); with the bill it completes | job Completed |
| 13 | Worker | record the cash amount (write-once) | job closes as Cash collected; resident is asked to rate; push arrives |
| 14 | Resident | rate (three scores + hire again), optional comment | job Reviewed |
| 15 | Admin | Jobs: open the job | full timeline visible, audit entries for each step |
| 16 | Admin | Reviews: the new review is listed | listed, not hidden |

## 5. Edge cases and negative tests

**Customer / worker flow**
- N1 Lock rule (docs/DECISIONS.md, 12 Nov): worker A quotes, the job shows **Quoted** to the customer and disappears from workers B and C (they cannot quote it). The customer rejects: the job is **Open** again at once, B and C see it, A does not and cannot re-quote (A keeps a bare Rejected card). B quotes, the customer accepts: the job is **Scheduled**, only B sees it; A and C cannot.
- N2 Resident taps Replace worker on a Scheduled job: job goes back to Open, old worker is excluded and told neutrally, a new push goes out.
- N3 Resident cancels an Open job; resident requests cancellation on a Scheduled job; admin decides it.
- N4 Quote unanswered: the job stays Quoted (invisible to other workers) until the customer rejects it or the posting expires (known gap, section 9).
- N5 Worker cannot complete a job with materials without a bill; cannot attach a bill before the job is started; cannot change the cash amount after it is recorded.
- N6 Resident files "Report a problem" and "I feel unsafe"; admin sees both in Reports, unsafe first.
- N7 A rating below 3 files a poor-work report automatically.
- N8 Offline: turn off data on the worker phone, try an action: friendly message, no crash, retry works.
- N9 Kill the worker app, post a job: push still arrives; tapping it opens the right job.
- N10 Two residents at once: neither sees the other's job, quote or phone.

**Admin portal**
- A1 Verification: approve a pending worker; reject one with a reason; send one to Visit HQ.
- A2 Suspend an active worker: their sessions end, their live jobs are flagged "under review"; reactivate.
- A3 Cancel a job as staff with a reason; resume or replace a flagged job.
- A4 Cancellation requests: approve one, decline one with a note.
- A5 Helpline log: log a call, mark a call-back done.
- A6 Settings: change a window, add a category, deactivate a phase, invite staff (link shown once, works once), remove staff.
- A7 Sign-out, then open a portal URL directly: redirected to sign-in. After 2 days the portal asks for a new emailed code (6 Dec decision); sensitive actions do not ask for one (18 Nov decision).

## 6. Automated checks (run on every push by `.github/workflows/ci.yml`)

| Check | Command | Today |
| --- | --- | --- |
| Config guard | `npm run safety:supabase`, `npm run safety:test` | green |
| Worker typecheck, lint, 251 unit tests | `npm run worker:typecheck`, `worker:lint`, `worker:test` | green |
| Admin typecheck, lint, 55 unit tests | `npm run admin:typecheck`, `admin:lint`, `admin:test` | green |
| Database, 34 files, 1339 assertions | `npm run db:local -- test db` (CI: `supabase test db`) | green |
| Concurrency, local only (3 workers claim one job; resident accepts two quotes) | `bash supabase/tests/concurrency/claim_race.sh`, `accept_race.sh` | green (11 Nov: exactly 1 of 3 wins, different winners on repeat) |
| Edge Functions | `deno test` in `supabase/functions/admin-2fa` (15) and `send-push` | green |
| Customer app (its own repo) | `./gradlew jvmTest` | run before every customer PR |

CI is read-only (no secrets, no deploys). It does not replace sections 4 and 5.

## 7. Security checks before a demo

- `npm run safety:prod-ready`: lists the blockers for production. A DEV demo may carry them, but they must be known and written down (section 9).
- Admin portal response headers: `Content-Security-Policy` has a nonce and no `unsafe-inline` for scripts; session cookies are HttpOnly (browser devtools, Application tab).
- A resident cannot read another resident's job or quote; a worker cannot read a quote that is not theirs (covered by pgTAP; spot-check in the apps).
- No service-role key, Brevo key, FCM key or Expo token appears in any app bundle, repo file or chat.
- Credentials exposed earlier (Brevo key, Expo token) must be **rotated before the admin portal is deployed**.
- Step-up: with a session whose last code is older than 15 minutes, flip a category switch in Settings: you land on "Confirm it is you", get a code, and return to Settings; the next change saves without asking. Same for invite staff, suspend, cancel a job.
- Idle logout is OFF in production (`IDLE_LIMIT_MS = Infinity`, owner 14 Nov). To test only the mechanism, run with `IDLE_LIMIT_SECONDS=60`: after a minute without a request the next click returns to the sign-in page with the idle message. There is no session limit: a verified admin session lasts until sign-out (owner rule, reaffirmed 5 Dec 2026; migration 0097 removes the 12-hour limit of 0095).
- Turnstile: the sign-in page shows the check; with the secret set, a sign-in without a passed check is refused; with Cloudflare unreachable it is refused (fails closed).
- Worker build: `expo prebuild` manifest has no `SYSTEM_ALERT_WINDOW` and no `WRITE_EXTERNAL_STORAGE`, `usesCleartextTraffic=false`, `allowBackup=false`; sign-in, photo pick, voice note, push and bill upload still work on the release-style build.
- CI: the gitleaks job is green; no secret appears in the history.

## 8. Rehearsal log and exit criteria

The milestone "Complete DEV demo readiness" is reached when all of these hold:

| Requirement | Evidence |
| --- | --- |
| Customer app completes the lifecycle (section 4 steps 2 to 14) | rehearsal log |
| Worker app completes the lifecycle on a real phone | rehearsal log |
| Admin portal verification and management work on the deployed URL (A1 to A7) | rehearsal log |
| All three apps use the same DEV backend, changes show in the other apps | steps 4, 7, 11 |
| Push delivery verified with the worker app closed (N9) | screenshot or recording |
| Two independent residents and at least 3 workers took part (N10, step 6) | cast list |
| Two full rehearsals with zero blocking failures | the table below |

| Rehearsal | Date | Build / commit | Participants | Failures | Pass |
| --- | --- | --- | --- | --- | --- |
| 1 | | | | | |
| 2 | | | | | |

## 9. Known gaps (decide, document, do not hide)

These do not block a DEV demo but block a real-user pilot:

- No production Supabase project; DEV is the free tier (no real backups, can pause when idle).
- `safety:prod-ready` blockers: CAPTCHA, Twilio Verify (5 wrong guesses per code), the admin second factor (emailed code today), session time limits.
- Sign-in code channel: dev build is SMS, the decision was WhatsApp; real numbers need a working Twilio sender.
- An unanswered quote keeps the job locked until the posting expires (no timeout).
- Pending answers from Shariq (docs/OPEN-QUESTIONS.md, 10 Nov): is the bill still required at Complete Job, should the customer get a "bill added" push.
- Admin portal is deployed on Vercel; hosted email delivery of the second-factor code is unproven.

## 10. Admin portal QA record (13 Nov 2026)

The admin portal has its own log: `docs/ADMIN-QA.md` (click-through of every screen and action, the bugs found and fixed, the independent audit, what is still open). Counts on 13 Nov: 76 portal unit tests, the attack drill (then `scripts/challenge-admin-local.mjs`, 39 of 39; since 18 Nov `scripts/challenge-admin-session-local.cjs`, 46 of 46), 36 pgTAP files with 1,406 assertions, 256 worker tests. Re-run the drill and the click-through on the **deployed** portal before announcing it (real emailed code, Turnstile, documents and voice from real uploads, a stale session sent to the new-code page and back).

## Report tracking and suspension notices (14 Nov 2026)

On the phone, with a staff account in the portal: (1) a worker files a report on a started job: a "We received your report" notice appears and My reports shows it as Submitted; (2) staff open the case (Keep open): "Your report is being reviewed", status Under review; (3) staff decide Warning, Suspend or Close: "Your report is resolved" with Action taken or Closed, and nothing about the other person; (4) the person warned gets the warning, the person suspended gets the reason and end date (try 1 day, then wait for the sweep, or set the end date in the past in the database); (5) a suspended worker sees the reason and end date on the status screen; (6) with the app closed, the same notices arrive as pushes (after the function is deployed). Automated: pgTAP `report_tracking.test.sql`, worker `features/myreports` and `features/notifications` tests, `send-push` Deno tests, admin `features/users/rules.test.ts`.

Verification decisions (14 Nov): in the portal choose "Ask for changes" for a worker with a reason such as "Upload a clear photo of your CNIC". On the phone: (1) the status screen leaves "pending" by itself within a few seconds; (2) the sign-up screens show a yellow "DHA staff asked for changes" banner with that text; (3) the notice says "What to fix: ..."; (4) with the app closed, a push "Changes needed" shows the same text (after the function is deployed). Repeat for Visit HQ and Reject (the reason shows on the status screen).

## Added 15 Nov: busy worker and reopened applicant

- **Busy worker (needs migration 0057 on the project, a worker build from current source, and a customer):** (1) worker A has a job `in_progress`; (2) another matching job is still in A's feed (a busy worker sees jobs); (3) A accepts it: no refusal, the job screen opens and a popup asks "How long will your current job take?"; (4) the customer sees NO quote yet; (5) A types 20 and sends; (6) the customer gets "quote received" and the quote shows the time (needs the customer app of PR #17); (7) if A closes the popup, a banner offers it again; (8) after 30 minutes without an answer the quote is withdrawn, the job is open again and A gets "Your quote was withdrawn"; (9) A cannot press Start on a second job while the first is in progress; (10) a second claim while one answer is owed says to answer the other quote first. Automated: `supabase/tests/worker_one_job_at_a_time.test.sql` and `scripts/challenge-busy-worker-local.cjs`.
- **Reopen a rejected applicant (admin):** open a rejected worker, "Let them apply again", write a note, type a fresh code: the worker app shows "changes needed" with the note, the worker edits and resubmits, the application is pending again.

## Added 21 Nov: keyboard, distance dropdown and the demo E2E

Phone checks that unit tests cannot do (run on the moto g05 and on an iPhone in Expo Go):

- **Keyboard:** on every screen with a text box (Report a problem, Settings > Support, personal details, change phone, quote, cancel, cash, work, references, about, introduction, sign-in and code) tap the box. The **Submit / Save button must stay in reach** (visible, or reachable by scrolling) with the keyboard open; no big blank gap above the keyboard and no screen that lifts twice. Known open: on Report a problem and Support the Send button sits at the end of the form (a fixed footer was tried and reverted, see DECISIONS.md 21 Nov).
- **Open jobs distance dropdown:** tap "Any distance": a white card opens under the button with 1, 2, 3, 5, 10 km and Any distance; the chosen option is bold green with a tick; each option filters the list; tapping outside or the button closes it; the arrow flips while open. Check it also on the Android phone (taps on the card must register).
- **Current job time:** with a job in progress, quote a job whose visit is within 6 hours: the full screen appears; for a visit later than 6 hours it must not.
- **Demo E2E:** the full story, the demo data and the bug log are in [DEMO-SCRIPT.md](DEMO-SCRIPT.md) (sections 3 to 6).

## DHA fee and My Dues, live checklist (22 Nov 2026)

Done by the owner on the phone and in the portal against DEV (fee 20 percent, minimum Rs 50, 5 days): (1) the quote shows "Your price, DHA fee, what you get"; (2) cash recorded on a finished job creates a due; (3) My Dues, a due card and its detail; (4) the account cards under "Where to pay"; (5) payment with a screenshot and transaction ID; (6) staff Confirm; (7) staff Reject and the worker's red message with the reason; (8) Waive with a reason; (9) Record office cash; (10) manual Suspend, the Suspended screen, sign-in landing on it, then reactivation; (11) search in My Dues; (12) the Dues card on the worker profile. Not yet seen live: the warning message, the overdue state, the daily reminder, push for dues on a real Android build, the customer view in Shariq's app with the fee on. Automated: pgTAP supabase/tests/dues.test.sql (section 14 is the search), worker features/dues tests, admin features/dues tests.

## Screenshot check of dues payments (24 Nov 2026, migration 0080)

Automated: pgTAP `supabase/tests/dues_screenshot_check.test.sql` (every rule, exact amounts, part payments, reused ID and picture, receiver matching, nothing readable, closed table and functions for every app role, staff see the check and the worker never does, the trigger never breaks a payment); admin `features/dues/screenCheck.test.ts` and the parse test in `dues.test.ts`; reader service `services/screenshot-reader/tests` (pytest, no OCR engine needed). Results on 24 Nov: pgTAP 51 files pass on the hosted TEST project, admin 149, reader 47. **Not yet done:** the accuracy run on 30 to 50 real small-transfer screenshots (see services/screenshot-reader/README.md), the real OCR engine on a server, and a live check on DEV (needs `db push` and the Vault entries).


## Added 26 Nov: full check of everything that needs no approval (dues, reader, worker app)

Run on 26 Nov 2026 by Claude Code; results:

| Check | Result |
|---|---|
| pgTAP, hosted TEST project (`node scripts/test-db-hosted.cjs`) | all 51 files pass (includes `dues.test.sql` and `dues_screenshot_check.test.sql`) |
| Worker: typecheck, lint, `npm run worker:test` | clean, 361 pass |
| Worker: `npx expo export --platform android` | bundles (4.2 MB) |
| Admin: typecheck, lint, tests, build | clean, 150 pass (134 in the standalone repository) |
| Edge Functions: `deno test` send-push and admin-2fa | 11 and 15 pass |
| Reader: pytest (`services/screenshot-reader`) | 53 pass (6 new on the real `Io` class with a mock transport) |
| Real PaddleOCR on 8 fake screens (`tools/try_ocr.py`) | 35 of 35 checked fields right, about 4.5 s each; 15 dark, blurred and compressed copies also 75 of 75 |
| DEV migrations (`supabase migration list --linked`) | local and remote match through 0080 |
| DEV objects of 0080 | trigger and crons present; anon and authenticated cannot read `dues_payment_checks` or run `dues_check_apply`; Vault `reader_url` and `reader_secret` absent (reader off) |
| Secret scan of tracked and untracked files | none found |

**Dues, what each side was checked to do:** the worker sees dues, paid and left (`my_dues`, checked on DEV); sending a payment needs a screenshot and a transaction ID, refuses an amount above what is owed, refuses a repeated transaction ID, allows at most 3 pending (`dues.test.sql`); staff see paid so far, left, overdue, next due, per-job fee, paid and left, each payment with when it was sent, the screenshot link, status and who confirmed it, and (from 26 Nov) a last-payment line.
**Not done:** nothing was tried on a phone (crest, Email Support, Back to Home); the paying path was not run live on DEV because the test worker owes Rs 0 (a new completed job creates a new due); the accuracy run on 30 to 50 REAL screenshots; the Docker image was never built; the reader is off by Shariq's decision.

## Added 26 Nov (later): payment detail, menus, customer Worker details

| Check | Result |
|---|---|
| pgTAP, hosted TEST project (`node scripts/test-db-hosted.cjs`) | all 52 files pass (new: `dues_payment_detail.test.sql`: roles, other worker, exact overlaps, waived due excluded, rejected, projection, office cash with credit, sum equals what My Dues shows paid) |
| 0081 on DEV: read-only call as the test worker | each payment shows the right dues: Rs 160 paid DW-2095, DW-2094, DW-2783; Rs 50 bank paid DW-2092; Rs 50 office cash paid DW-2719; rejected paid nothing; the pending Rs 50 would be all credit |
| Generated types from DEV | identical to the committed file |
| Worker: typecheck, lint, tests, Android bundle | clean, 373 pass (new guards in `lib/menuRules.test.ts`: one home for each menu item, Help in the Settings look, tappable Home photo and payment cards, no white spacer circle) |
| Customer app: `:feature:jobs:jvmTest` | 228 pass, 0 failures (3 new view model tests); `assembleDevDebug` builds |
| Customer app on the emulator | the dev build installs and opens at the sign-in screen; **the Worker details screen itself has not been looked at yet** (the owner signs in) |

**Not done:** the phone checks of the worker changes (crest, Email Support, Back to Home, menus, Help, payment details); the screenshot of the new customer screen for the PR.

## Added 5 Dec: security audit and tenant isolation

- [ ] After every migration that adds a table, view, storage bucket, policy, grant or id-taking function: add it to `tests.visible()` or `tests.attack()` in `supabase/tests/tenant_isolation.test.sql` and run `node scripts/test-db-hosted.cjs --only tenant_isolation`. A new `admin_*` function is covered automatically.
- [ ] Before a release: `node scripts/audit/anon-probe.cjs apps/worker/.env` must print "No findings" (0 tables, 0 functions, empty buckets for an anonymous caller).
- [ ] `npm audit` (0 advisories), `npm run safety:supabase`, and the gitleaks job in CI stay green. `npm run safety:prod-ready` still lists three production blockers (CAPTCHA, Twilio Verify, session limits).
- [ ] After deploying `admin-2fa` and `admin-password-reset` (supabase-js 2.118.0): sign in once with the emailed code and run Forgot password once.
- [ ] **(Replaced on 6 Dec: 2 days, migration 0110.)** Admin session lifetime: a verified admin session lasts until sign-out (owner rule, reaffirmed 5 Dec 2026; migration 0097 removes the short-lived 12-hour limit of 0095; idle logout is off). A signed-in admin who comes back after a long time must NOT be sent to the code page. Covered by pgTAP `admin_step_up` and `admin_second_factor`.

## Added 22 Dec: worker app hardening

| Check | Result |
|---|---|
| Worker tests, types, lint, Android bundle | 538 pass (478 before), clean, bundle built |
| Main new tests against the old code | they fail there, as they should |
| Sign-out with the real Supabase client (online, offline, offline with an expired session) | no session left, SIGNED_OUT sent |

**Not done:** nothing was tried on a phone. The seven phone checks are in docs/WORKER-APP.md, last section.

## Added 22 Dec: admin portal speed and customer pull request #32

| Check | Result |
|---|---|
| Admin tests, types, lint, build | 292 pass (standalone copy 273), clean |
| Real clicks in a browser with added delay | every click reacts at once, no console errors |
| `system_health`, `privilege_guard`, `default_privileges` on TEST after 0139 | pass |
| CI for `147e122` and `4dc3241` | green |
| Customer pull request #32 | 437 JVM tests pass, Android compiles; "Guards" check fails on three older lines |

**Not done:** customer fixes on a phone, iOS compile.

## Added 23 Dec: worker app rules (0145 to 0147) and unsafe reports

| Check | Result |
|---|---|
| All 99 pgTAP files on TEST | pass; the three new files fail against the old functions |
| Two workers, or a worker and staff, at the same moment (two connections, TEST) | no double due, no double report |
| Worker 542, portal 294 (standalone 275 and 2 skipped), guards 68, Edge Functions 73 | pass |
| Portal case page of an "Alert DHA only" report and of a normal unsafe report | read against a fake database, both as intended |
| Customer pull request #35 | 231 jobs-module tests pass, the shared Android code compiles; four planted mistakes were caught |
| First run of the missing-cash fee on DEV | charged exactly the three expected test jobs |

**Not done:** nothing of this was tried on a phone, no iOS build, not seen in a signed-in live portal. Phone steps: [E2E-TEST-CHECKLIST.md](E2E-TEST-CHECKLIST.md), part 3.7.
