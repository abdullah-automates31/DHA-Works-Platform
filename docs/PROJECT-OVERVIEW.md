# DHA Works: project overview (state on 5 Dec 2026)

One page that says what exists today across the admin portal, the worker app, the customer app and the backend. It is the entry point; the details are in the documents it links. When this page and an older document disagree, this page and [HANDOVER.md](HANDOVER.md) section 0 are newer, and [DECISIONS.md](DECISIONS.md) wins conflicts about rules.

## 1. The three products and where each lives

| Product | Who uses it | Tech | Where the code is | State |
| --- | --- | --- | --- | --- |
| **Worker app** (`pk.dhaworks.worker.dev` in dev builds) | Plumbers, electricians, AC technicians, painters, carpenters, cleaners and similar | Expo SDK 58, Expo Router, TypeScript, Android first | `apps/worker` in this repository | Built and tested; 419 unit tests; standalone EAS dev builds on the Moto and the emulator |
| **Admin portal** | DHA staff | Next.js 16, TypeScript, Vercel (Dublin) | `apps/admin` here, and a standalone copy `abdullah-automates31/Dha-Works---Admin-Portal` (`main` deploys on Vercel); the two copies are kept in step by copying files | Built, tested, live at https://dhaworks-admin-portal.vercel.app |
| **Customer app** (residents) | DHA residents | Kotlin Multiplatform (Android first), **not Expo** | Shariq Bhai's own repository `ShariqKhan96/DHAWorks-Customer`; we only open branches and pull requests, never push to `main` | Shariq's app; our changes are open pull requests #9, #15, #17, #19 to #27 (see section 6) |
| **Backend** | all three | Supabase: Postgres with Row Level Security, Auth, Storage, Realtime, Edge Functions | `supabase/` here | 99 migration files (0001 to 0096; 0018 and 0019 are unapplied proposals in `supabase/proposals/`); hosted DEV at 0096 |

Product in one line: a verified resident posts a repair job with photos, an approved worker quotes a price and an arrival time, the resident accepts, the work is done and **paid in cash**; DHA staff verify everyone and handle reports; DHA takes a fee from the worker's labour price (ships OFF until staff set the rule).

## 2. Environments and accounts

- **Hosted DEV** `xiozwoocisesgmegewww` (free tier, fake and test data only): what all apps use. **Hosted TEST** `bqjzzjhwcxvomcabpyfm`: pgTAP and attack drills (folder `C:/Users/Abdullah Ali/dha-works-testdb`, never link this repository to it). **No production project exists yet.**
- Never touch the Relay project or the abandoned `dha-suite` ref `qfxpluotmrxmxqseelnh`; the Supabase connector in the chat tools belongs to an old account.
- **No Docker** (owner, 20 Nov): never start Docker Desktop or the local stack.
- Edge Functions on DEV: `admin-2fa` (emailed sign-in code via Brevo), `admin-password-reset`, `send-push` (FCM push for both apps; called by a notifications trigger and a 10-minute retry cron).
- Branches: work on `dev`; `main` is production and is never pushed. Standalone portal `main` deploys on Vercel: push only on the owner's explicit yes. `supabase db push` to DEV and function deploys only when the owner asks in the current chat.
- Time: every day boundary in the database and the portal is **Karachi time** (Asia/Karachi, no daylight saving).

## 3. The database in short (source of truth: [DB-API-DESIGN.md](DB-API-DESIGN.md))

- **Business rules live in the database.** The job lifecycle is a state machine: `draft, open, interested, quoted, scheduled, in_progress, completed, cash_collected, reviewed`, plus `disputed, cancelled, expired` (`accepted` unused). One SQL function (RPC) per transition checks the caller's role and the current status, updates, and writes the audit log in one transaction.
- **Tables (public schema):** profiles, worker_details, worker_categories, worker_areas, worker_references, worker_requests, verification_documents, verification_decisions, addresses, categories, service_areas, jobs, job_photos, job_private, job_interests, job_views, job_events, quotes, quote_time_requests, cash_records, cancellation_requests, reports, report_notes, report_photos, report_calls, reviews, notifications, device_tokens, resident_preferences, helpline_calls, staff_invites, staff_notes, app_settings, audit_log, worker_dues, dues_payments, dues_pay_accounts, dues_payment_checks, and the admin sign-in tables (admin_verified_sessions, admin_reset_challenges, admin_reset_signins and the unused TOTP ones). Grants are least privilege: a new table or view gets no app-role privilege, and `quotes` has **column-level** grants, so every new column needs an explicit grant (0087).
- **Main migrations by theme:** 0085 booking-time flow; 0086/0090 editable job rules; 0088 overdue and auto-close; 0089 person codes (W-2001, R-2001); 0090 ratings and account closure; 0091 arrival at any hour; 0092 worker switches really switch off; 0093 bill from Scheduled plus a `bill_attached` customer notice; **0094 admin dashboard v3**. Dues and the DHA fee: 0071 to 0081. Admin: 0040, 0063 dashboard, 0064 settings, 0068/0069 password reset. Busy worker: 0057/0058/0070. Full list in [HANDOVER.md](HANDOVER.md) section 3 and `supabase/migrations`.
- **Tests:** 62 pgTAP files, all green on TEST (run `node scripts/test-db-hosted.cjs [--push] [--only name]`); pgTAP must run as the app role (worker, resident, admin), not as the owner.

## 4. Worker app (`apps/worker`; [WORKER-APP.md](WORKER-APP.md))

- Sign in with phone and a six-digit OTP (WhatsApp now, SMS later); register with documents (CNIC, police certificate, photo); wait for staff approval; suspended screen with owed amount and support contacts.
- Tabs: **Home** (today's jobs, Overdue chip), **Open jobs** (feed matched by category and phase, Newest/Nearest, "within X km"), **My jobs**, **Profile** (Available today, Job reminders, My dues, My introduction). Job screens: detail, quote (labour and materials, an arrival time: five quick times or any time from 12 AM to 11:30 PM on the customer's day; "WHAT YOU GET" after the DHA fee), status (Start job, complete, material bill, record cash), customer details after acceptance, cancel, report, cash.
- **Settings** (personal, professional, service area, verification and documents, notifications, privacy, change phone, support, close account), My reports, Reviews (stars only), Help and support, notifications with push, **My Dues** (due cards, payment detail, pay by JazzCash, Easypaisa, bank or office cash with a required screenshot).
- **Rules worth knowing:** a busy worker (a job in progress) can still quote and be scheduled but cannot start a second job for another customer or day; a scheduled job shows **Overdue** 2 hours after the agreed time and the worker answers with Start job or "I could not come"; the material bill can be attached from Scheduled; "Available today" off hides the feed and new-job notices; before a quote is accepted a worker never sees the resident's name, phone or address.
- **App-wide error screen** ("Something went wrong" with Restart; missing-config screen); a hidden crash test exists only in dev builds (Settings, tap Version 7 times).
- Lists show 20 cards, then Show more. 419 tests; typecheck and lint clean.
- **Builds:** the dev APK is **standalone** (no dev client; Metro cannot serve it). Update a phone with `npx eas-cli build --profile development --platform android --non-interactive --no-wait` from `apps/worker`, then `eas build:view <id> --json`, download, compare the size with `curl -sIL` Content-Length, and `adb -s <serial> install -r`. A free-tier build waits in a queue for about an hour. Current build **4a9f9042** (commit 09a976d) is on the Moto `ZY32LMKVK3` and on the emulator `Pixel_9_Pro`.

## 5. Admin portal (`apps/admin`; [ADMIN-PORTAL.md](ADMIN-PORTAL.md), [ADMIN-QA.md](ADMIN-QA.md))

- Staff sign in with email, password and a six-digit code emailed by `admin-2fa`; the code is asked only at sign-in; a verified session lasts until sign-out (owner rule, reaffirmed 5 Dec 2026; 0097 removes the 12-hour limit of 0095; idle logout is off). Cloudflare Turnstile on the password step; Forgot password flow (0068/0069).
- Pages: **Dashboard**, Workers and Residents (review queues, approve / ask for changes / visit HQ / reject, reopen a rejected applicant), Jobs (list with stage filter, job page, cancellation requests), Reports (cases, notes, outcomes no action / warning / suspend), Helpline log, Worker requests (support, documents, closures), **Dues** (confirm or reject payments, waive, office cash, warn, payment accounts, Dues tab on the worker profile), Reviews, Users, Search, Settings (rules, categories, phases, helpline per app, DHA fee and dues, staff invites, audit log, system status).
- **Dashboard v3 (4 Dec, migration 0094):** Needs attention now includes **Overdue visits**; **Today's operations** (Karachi day: scheduled today, in progress, completed today, overdue, upcoming 8); **DHA fees** (collected, outstanding, awaiting confirmation, waived; never worker cash). Still to build from the dashboard blueprint: worker and resident count blocks, quality snapshot, category table, last-refreshed time.
- Rules: never the service-role key in the portal; every page and action calls `requireAdmin()`; new admin database functions need `is_admin()`, an audit row and pgTAP for wrong callers; no `select('*')`; lists are paged; signed URLs are short-lived.
- 159 unit tests in the monorepo (142 in the standalone copy, which deliberately lacks the dues screenshot-check files).

## 6. Customer app and our pull requests to Shariq's repository

Branch plus pull request only, branched from a fresh `origin/main`; configuration only through `scripts/secrets/pull.sh`; post replies only after the owner approves the text; never send messages for the owner. Open pull requests (4 Dec): **#9** dev and prod builds; **#15** no sign-in flash (conflicts); **#17** busy worker finish time on the quote (conflicts; a rebased copy exists locally); **#19** keep the session out of backups; **#20** shrink the release build; **#21** Worker details mirrors Customer details; **#22** My jobs ten cards then Show more; **#23** Customer Settings page; **#24** visible error messages; **#25** booking time flow (worker proposes the arrival time); **#26** overdue scheduled jobs and "Worker did not come"; **#27** My jobs 20 cards per page. Shariq has merged nothing since 19 Nov. Customer notifications (50 per page) and My reports are not changed to 20 yet. The Moto has a local merge of the open pull requests (`local-test-all`); the emulator has an older local customer build.

## 7. Money rules

- Payment is **cash**, between resident and worker; the worker records the amount, the customer confirms, and a mismatch becomes a report.
- **DHA fee:** a percentage of the worker's LABOUR price (with a minimum), taken out of the quote, so the customer pays the quote only; the worker owes the fee to DHA after recording the cash; it ships OFF (0 percent) until staff set it. Customers can never read the fee (0072). Dues are cleared oldest-first by confirmed payments; waived dues do not count; overpayment stays as credit. Suspension is manual. There are no refunds.
- The automatic payment-screenshot reader exists but is **OFF** (Shariq, 26 Nov: DHA staff approve by hand; the QR / P2M flow comes later). No payment screenshot may leave our own system (no third-party OCR or AI).

## 8. Owner rulings and standing rules (full list in [DECISIONS.md](DECISIONS.md))

- No Docker; no third-party services for sensitive data; no authenticator app (the emailed code stays); open-source libraries are fine.
- Ask first: commits and pushes (except "commit and push to dev" when the owner says so), `db push` to DEV, `main` pushes, function deploys, deleting data. The owner sends messages to Shariq; the assistant only drafts them.
- Production and Apple Store items are set aside by the owner (3 Dec). Apple Developer account comes later (Shariq), so there is no iOS push yet.
- Replies in English by default; Shariq messages as short plain paragraphs.

## 9. Tests and checks (5 Dec)

pgTAP 63 files green on TEST (including `tenant_isolation`); worker 419; admin 159 (standalone 142); screenshot reader 53 (OFF); `deno test` send-push 13, admin-2fa 15 and admin-password-reset 17; attack drills `scripts/challenge-*-local.cjs --hosted`; customer repository `./gradlew jvmTest`. Run the full journey with [E2E-TEST-CHECKLIST.md](E2E-TEST-CHECKLIST.md) (written 3 Dec, not yet run end to end).

## 10. What is open

See [MVP-READINESS.md](MVP-READINESS.md) (3 Dec audit: not production-ready) and [OPEN-QUESTIONS.md](OPEN-QUESTIONS.md). The owner's list for 4 Dec: (1) error screen test on the new build (Settings, tap Version 7 times, Restart); (2) bill card test on a Scheduled job plus the customer's `bill_attached` notice; (3) the full job cycle on both phones; (4) decide crash logging (own Supabase table versus a service; the no-third-party rule applies); (5) read and send the draft message to Shariq (the owner sends it). Also open: Terms and Privacy pages, closure-flow tests, admin optimisation list, merging the customer pull requests, and the remaining dashboard blueprint items.


## 11. Security (5 Dec 2026)

**CHANGED 6 Dec 2026: the owner replaced this with a 2-day sign-in limit (migration 0110); the text below is history.** A verified admin session lasts until sign-out (owner rule, reaffirmed 5 Dec 2026; migration 0097 removes the short-lived 12-hour limit of 0095; idle logout is off); storage file names are guarded (0096); `npm audit` is 0; the git history has no secrets. The 5 Dec audit found no way for a user to reach another user's data and left a permanent guard, `supabase/tests/tenant_isolation.test.sql`, plus a live probe, `scripts/audit/anon-probe.cjs`. Details and the open owner items: [SECURITY.md](SECURITY.md) section 22 and OPEN-QUESTIONS 41 to 47.
