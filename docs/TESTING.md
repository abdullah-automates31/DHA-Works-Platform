# Testing Strategy

CI exists (`.github/workflows/ci.yml`: config guard, worker and admin checks, gitleaks, pgTAP, Edge Function tests for admin-2fa and send-push, screenshot reader tests), but run the checks below locally before each change; the hosted TEST project is the main test bench (see "Update 20 Nov 2026"). The database comes first (build order: DB and APIs, then mobile apps, then admin), so database tests carry the early weight.

## Layers

| Layer | Tool | What it covers |
| --- | --- | --- |
| Database | **pgTAP** | RLS rules, every state transition, accept-quote race, expiry sweep, cash rules |
| Shared logic | **Vitest** | Validation (Zod), quote totals, money helpers |
| Mobile UI | **Jest + React Native Testing Library** | Key screens and forms |
| Admin web | **Playwright** | Approve a worker, resolve a report |
| End to end (mobile) | **Maestro** | Post job, interest, quote, accept, complete, cash, rate |

## What runs today (30 Oct)

- Database: `npm run db:local -- test db` (pgTAP, 838 assertions in 24 files), `npm run db:local -- db lint --local`, `bash supabase/proposals/run_proposal_test.sh`.
- Config safety: `npm run safety:test` (22 tests, including the pre-push commit check against a temporary git repo) and `npm run safety:supabase`. Verified locally on 30 Oct: all five static test OTPs sign in and a wrong code returns 403.
- Worker app: `npm run worker:typecheck`, `worker:lint`, `worker:test` (226 node:test unit tests of the pure rules and call helpers, including phone/WhatsApp OTP request/verify and error mapping), `npx expo export --platform ios|android`.
- End-to-end scripts against the local stack drive the real RPCs and storage with the app's own functions (details in [WORKER-APP.md](WORKER-APP.md)). No device or UI-automation tests yet; Android untested on a device.

## Must-have tests (highest value first)

1. **RLS matrix.** For each table: a resident, a worker, an unapproved or suspended user and an unrelated user cannot read or write what they should not. Includes: a worker cannot see competitors' quotes; a worker cannot read reviews; plot number and phone are hidden until acceptance.
2. **Accept-quote race.** Two accepts at the same moment (or two quotes accepted on one job): exactly one succeeds; the others become "not selected".
3. **State machine.** Every legal transition works; every illegal one is rejected (for example Completed before Scheduled, accepting an expired or cancelled job).
4. **Quote integrity.** Total is computed on the server from labour, materials and other; a tampered total is rejected; "other" needs a reason; a sent quote cannot be edited; one live quote per worker per job.
5. **No re-quote.** A worker whose quote was rejected cannot quote the same job again; other workers can.
6. **Expiry.** An open job older than 24 hours with no accepted quote becomes expired, its quotes expire and both sides are notified; accepted jobs do not expire; a draft never expires; repost copies the job.
7. **Cash rules.** Either side can record first; amounts are write-once; equal amounts close the job and store the difference from the quote; unequal amounts still close the job as Cash collected with `matched = false` (no dispute, no report).
8. **Reports window.** Allowed from Scheduled until the setting's days after completion; blocked before and after; staff can still update existing reports.
9. **Verification gating.** Pending, needs-changes, rejected and suspended users cannot post, quote or see the feed.
10. **Storage access.** Another user's CNIC link cannot be opened; signed URLs expire.
11. **Audit log.** Cannot be updated or deleted by any role.
12. **Review rule.** One review per job, only by that job's resident, only after Cash collected.

## Manual checks before each release

- Supabase security advisor: zero warnings.
- Abuse attempts: guess job IDs, post a job in another phase, read another user's document, request a phone number before acceptance.
- Worker auth: request a code for each local test number and confirm no WhatsApp/SMS is sent; verify the fixed OTP; a wrong code fails; approved can see the feed; pending, suspended, rejected and no-profile accounts cannot; a no-profile phone account can register a profile with `email = null`.
- Realistic device: a low-end Android phone on a slow connection; image and voice compression under the free-tier storage limit.
- Staging full run through the key flow with test accounts.

## Pilot

Small pilot with real DHA residents and workers once staging is clean: seed data, no blocking bugs. The free Supabase tier has no real backups, so use test data only until the upgrade.

## Update 20 Nov 2026: tests without Docker

Docker Desktop and the local Supabase stack are retired (owner decision, 20 Nov 2026). Database tests and attack drills run on the hosted TEST project `bqjzzjhwcxvomcabpyfm` (fake data only): `node scripts/test-db-hosted.cjs [--reset] [--push] [--only name]`, drills with `--hosted`. Details: docs/ADMIN-PORTAL.md, section "Testing without Docker".

- pgTAP: 47 files, 1,940 assertions, all pass on a freshly wiped test project (about 7 s a file). A failing file prints each failing check.
- Attack drills (all pass with `--hosted`): admin reset 71 checks (parts A to D plus hosted Part C against the deployed functions), admin sign-in session 46, busy worker 71.
- Deno: `admin-password-reset` 17 tests, `admin-2fa` 15. Portal: `features/auth/reset.test.ts` plus the existing suite.
- Lessons: `supabase db reset --linked` breaks a hosted project (use `--reset`); hosted OTPs are 8 digits; test a client-side navigation path, not only a fresh page load, after changing anything that loads a third-party script (the Turnstile crash).

## Tenant isolation test (5 Dec 2026)

- pgTAP is now **63 files, all passing on the hosted TEST project** (5 Dec). `supabase/tests/tenant_isolation.test.sql` is the cross-user guard: three strangers (a resident, an approved worker in the same category and phase, an approved worker in another phase) read 33 places holding another user's data and run 64 attacks each (direct writes, deletes, profile self-promotion, every id-taking RPC); the data must be identical afterwards and every `admin_*` function must refuse. It runs as the app roles, never as `postgres`.
- It was proved able to fail with six deliberate sabotages (open policies, a broken `is_job_owner`, an open storage policy, an unguarded `admin_*` function). Method and rules for adding to it: docs/SECURITY.md section 22.
- Live probe: `node scripts/audit/anon-probe.cjs apps/worker/.env` shows what an anonymous caller sees on the hosted project (expected: "No findings").
- Run: `node scripts/test-db-hosted.cjs --only tenant_isolation` (7 s).

## Update 19 Dec 2026: drills with the sign-in hook, and the obsolete busy-worker drill

- Hosted drills (`--hosted`, after `node scripts/test-db-hosted.cjs --reset --no-tests`): admin session 50, admin reset 71, sign-in ticket `scripts/challenge-signin-ticket-hosted.cjs` 15 (stops with exit 2 if the hook is off). 87 pgTAP files green on TEST (before 0130).
- While the Custom Access Token hook is ON in the TEST project, a direct admin password sign-in needs a ticket: the two admin drills fetch one first (service role, `admin_signin_ticket_issue`); with the hook off or before 0129 that call is harmless. `scripts/lib/hosted-test.cjs` exports `extractJson` (a balanced JSON reader; the old first-brace to last-brace parser crashed the reset drill).
- After ANY reset of a project that has the hook, run the ticket drill: a rebuilt project lacks schema usage for `supabase_auth_admin` and every sign-in fails 500 until migration 0130 is replayed.
- `scripts/challenge-busy-worker-local.cjs` is OBSOLETE since 0085 (fails about 30 of 49 checks by design; marked in its header); do not use it as evidence.
- Test files that read migration files skip when the portal runs outside the monorepo (standalone copy).

## Update 18 and 19 Dec 2026: worker app audit

- New pgTAP files: `upload_caps_rolling` (12), `report_limits` (12), `client_error_log` (20); each failed against the old rule or a broken copy before it passed. All 82 files green on TEST on 18 Dec (before the 19 Dec admin files).
- Worker tests: 469 (`features/crash/log.test.ts`, `features/network/rules.test.ts` added).
- A Node replace script on these CRLF files must normalise line endings and use a function replacement (a string replacement turns `$$` into `$`).

## Update 20 Dec 2026: looking at a page without signing in, and 404 pages

- **Admin portal pages need a session**, and the portal refuses framing (`frame-ancestors 'none'`), so iframes stay blank. To look at a page with headless Chrome, add a temporary public route under `/signin/` that re-exports the page, run `next dev` on a spare port, screenshot, then delete the route and stop the server (never commit it).
- **Headless Chrome will not go narrower than about 500 px with `--window-size`.** Emulate a phone through the DevTools protocol (`Emulation.setDeviceMetricsOverride`, e.g. 390x844 and 320x640) and compare `scrollWidth` with `clientWidth` to prove nothing overflows.
- **Worker app in a browser:** `npx expo start --web`; if edits do not show, restart with `--clear`. A web render is not a phone: fonts and gradients can differ (an absolutely placed SVG gradient painted over a plain sibling icon in the web build).
- **Customer app (Kotlin):** render a screen to PNG without a device: a temporary jvmMain file with `ImageComposeScene` and `:composeApp:jvmRun -DmainClass=... --args=<path without spaces>`; JAVA_HOME = Android Studio's JBR (JDK 21); `:composeApp:compileAndroidMain` proves the Android code compiles without the Firebase file; `composekit` guards `check-hardcoded-colors` and `check-layering` give false failures on Windows (backslash paths).

## Update 23 Dec 2026: numbers and how to run everything quickly

- **Today:** pgTAP 99 files, worker 542, admin 294, guards 68, Edge Functions 73 (`send-push` 25, `admin-password-reset` 17, `admin-2fa` 15, `admin-signin-ticket` 11, `storage-cleanup` 5), reader 53. Older numbers above are the state of their date.
- The app suites, the guards and the Edge Function tests do not depend on each other: start them side by side. pgTAP files each run in their own rolled-back transaction, so several can run on TEST at once.
- **A test counts only when it was seen failing.** Put the old function (or a planted mistake) back, run it, see it fail, then restore. The files of 0145 to 0147 were all checked this way.
- **Read the exit code of the program, not of a pipe:** `gradlew ... | tail` reports success when the build failed.
- **Portal page without a sign-in:** start the portal against a small fake database on localhost and read the page as text; add one screenshot for the layout.
