# DHA Works: project overview (state on 23 Dec 2026)

One page that says what exists today across the admin portal, the worker app, the customer app and the backend. It is the entry point; the details are in the documents it links. When this page and an older document disagree, this page and [HANDOVER.md](HANDOVER.md) section 0 are newer, and [DECISIONS.md](DECISIONS.md) wins conflicts about rules.

## 1. The three products and where each lives

| Product | Who uses it | Tech | Where the code is | State |
| --- | --- | --- | --- | --- |
| **Worker app** (`pk.dhaworks.worker.dev` in dev builds) | Plumbers, electricians, AC technicians, painters, carpenters, cleaners and similar | Expo SDK 58, Expo Router, TypeScript, Android first | Its own private repository `abdullah-automates31/DHAWorks-Worker` since 29 Dec (folder `DHA Works - Worker`); `apps/worker` here is an old copy, do not change it | Built; 544 unit tests. **The work since 7 Dec is in no phone build yet** (free EAS builds return 1 Jan 2027) |
| **Admin portal** | DHA staff | Next.js 16, TypeScript, Vercel (Dublin) | `apps/admin` here, and a standalone copy `abdullah-automates31/DHAWorks-AdminPortal` (`main` deploys on Vercel); a change goes into both | Built, live at https://dhaworks-admin-portal.vercel.app |
| **Customer app** (residents) | DHA residents | Kotlin Multiplatform (Android first), **not Expo** | Shariq Bhai's own repository `ShariqKhan96/DHAWorks-Customer`; we only open branches and pull requests, never push to `main` | Shariq's app; 20 of our pull requests are open (section 6) |
| **Backend** | all three | Supabase: Postgres with Row Level Security, Auth, Storage, Realtime, Edge Functions | `supabase/` here | 149 migration files, up to 0147; DEV and TEST have all of them. 0018 and 0019 are unapplied proposals in `supabase/proposals/` |

Product in one line: a verified resident posts a repair job with photos, an approved worker quotes a price and an arrival time, the resident accepts, the work is done and **paid in cash**; DHA staff verify everyone and handle reports; DHA takes a fee from the worker's labour price (0 until staff set the rule).

## 2. Environments and where changes go

- **Hosted DEV** `xiozwoocisesgmegewww` (free tier, fake data only): what all apps use. **Hosted TEST** `bqjzzjhwcxvomcabpyfm`: pgTAP and attack drills (folder `C:/Users/Abdullah Ali/dha-works-testdb`, never link this repository to it). **No production project exists yet.**
- **Where changes go (owner, 22 Dec, worker app changed 29 Dec):** worker app = `main` of its own repository `DHAWorks-Worker`; database files = branch `dev` here; customer app = always a branch and a pull request; admin portal = straight to the standalone `main` once tested, with `apps/admin` on `dev` kept in step. This repository's `main` is never pushed.
- **The owner's yes is needed each time for:** `supabase db push` to DEV, an Edge Function deploy, a secret, a settings switch or data on DEV.
- Never touch the Relay project or the abandoned `dha-suite` ref `qfxpluotmrxmxqseelnh`; the Supabase connector in the chat tools belongs to an old account.
- **No Docker** (owner, 20 Nov): never start Docker Desktop or the local stack.
- Edge Functions on DEV: `admin-2fa` (emailed sign-in code via Brevo), `admin-password-reset`, `admin-signin-ticket`, `send-push` (FCM push for both apps; called by a notifications trigger and a 10-minute retry), `storage-cleanup` (nightly; its switch is OFF).
- Time: every day boundary in the database and the portal is **Karachi time** (Asia/Karachi, no daylight saving).

## 3. The database in short (source of truth: [DB-API-DESIGN.md](DB-API-DESIGN.md))

- **Business rules live in the database.** The job lifecycle is a state machine: `draft, open, interested, quoted, scheduled, in_progress, completed, cash_collected, reviewed`, plus `disputed, cancelled, expired` (`accepted` unused). One SQL function (RPC) per transition checks the caller's role and the current status, updates, and writes the audit log in one transaction.
- **Tables (public schema, 49):** the list is in [DATA-MODEL.md](DATA-MODEL.md). Grants are least privilege: a new table or view gets no app-role privilege, and `quotes`, `jobs` and `cancellation_requests` have **column-level** grants, so every new column there needs its own grant.
- **Scheduled jobs (15, all named `dw-*`):** job expiry, reminders, overdue notices, dues reminders, the DHA fee when no cash was recorded, lifted suspensions, push retry, the analytics day table, and cleanups. System status in the portal shows each one.
- **Main migrations since 5 Dec:** 0098/0099 overdue notices and closure information; 0103/0105 dashboard periods and visit time; 0106/0119/0127 job lists; 0107 an area is needed to apply; 0108 cancellation flow; **0110 staff sign-in lasts 2 days**; 0111 to 0116 Analytics and worker verification; 0117 dues escalation; 0118 the worker's phone while a quote waits; 0120/0121 menu counts and quick search; 0122/0123 CNIC hardening; 0124/0125 upload and report limits; 0126 crash reports; 0128 to 0130 sign-in watch and ticket; 0131 replaced jobs; 0132 to 0134 two admins at once; 0135 to 0139 portal counts, system health and speed; 0140/0144 file cleanup; 0141 analytics day table; 0142/0143 quote pause; **0145 to 0147 worker app rules**.
- **Tests:** 99 pgTAP files, all green on TEST (`node scripts/test-db-hosted.cjs [--push] [--only name]`); a pgTAP file must act as the app role (worker, resident, admin), not as the owner.

## 4. Worker app (own repository `DHAWorks-Worker`; [WORKER-APP.md](WORKER-APP.md))

- Sign in with phone and a six-digit code (WhatsApp now, SMS later); register with documents (CNIC, police certificate, photo), trades and areas; wait for staff approval; a suspended screen with the owed amount and support contacts.
- Tabs: **Home** (today's jobs), **Open jobs** (feed by category and phase, Newest/Nearest, "within X km"), **My jobs** (Active, Overdue, Completed, All), **Profile** (Available today, Job reminders, My dues, My introduction). Job screens: detail, quote ("WHAT YOU GET" after the DHA fee), status, material bill, cash, customer details after acceptance, cancel, report.
- **Settings**, My reports (also reports about me), Reviews (stars only), Help and support, notifications with push, **My Dues** (due cards, payment detail, pay by JazzCash, Easypaisa, bank or office cash with a screenshot).
- **Rules worth knowing:** one worker quotes a job at a time; a worker may have at most 5 unanswered quotes and may change a quote once; a busy worker can be scheduled but cannot start a second job for another customer or day; a scheduled job is Overdue 2 hours after the agreed time; before acceptance a worker never sees the resident's name, phone or address; the customer's phone, plot and floor are hidden again 7 days after the job and while the worker is suspended; while the customer's request to cancel waits, Start, Complete and Record cash are off.
- **Since 11 Dec:** navy, white and sky-blue colours; an offline bar; crash reports in our own table; a "We can't find that page" screen; sign-out ends only this phone's session; every action button is locked against a double tap.
- **Builds:** the dev APK is **standalone** (Metro cannot serve it). Update a phone with an EAS build and `adb install -r` ([ENVIRONMENTS.md](ENVIRONMENTS.md)). The newest build is `4e7e8137` of 7 Dec. Expo Go works for a first look on an iPhone.

## 5. Admin portal (`apps/admin`; [ADMIN-PORTAL.md](ADMIN-PORTAL.md), [ADMIN-QA.md](ADMIN-QA.md))

- Staff sign in with email, password and a six-digit code emailed by `admin-2fa`. **A sign-in lasts 2 days, then a new emailed code is needed** (owner, 6 Dec, migration 0110; only the owner changes it). There is no idle logout and no authenticator app. Cloudflare Turnstile checks the password step; Forgot password works by emailed code.
- **Sign-in ticket** (a password sign-in only counts when it came through the portal): switched on for DEV on 20 Dec. A sign-in with it is not confirmed yet: on 23 Dec DEV holds one ticket and none was used.
- Menu: **Dashboard, Analytics** (with a monthly report and exports), Workers, Residents, Jobs, Cancellations, Reports, Helpline log, Worker requests, **Dues**, Reviews, Users, Settings (rules, DHA fee and dues, helpline, categories, phases, staff, audit log, system status, crash reports). Ctrl+K searches jobs and people.
- **An "I feel unsafe" report sent without a call** opens with "Do not phone the customer first. They may not be able to talk." (23 Dec).
- Rules: never the service-role key in the portal; every page and action calls `requireAdmin()`; people are read only through `admin_*` functions; new admin database functions need `is_admin()`, an audit row and pgTAP for wrong callers; lists are paged; signed URLs are short-lived; a failed list says "Not loaded", never "nothing".
- 294 unit tests here; 277 in the standalone copy (2 of them skipped there), which deliberately lacks the dues screenshot check.

## 6. Customer app and our pull requests to Shariq's repository

Branch plus pull request only, branched from a fresh `origin/main`; configuration only through `scripts/secrets/pull.sh`; post replies only after the owner approves the text; never send messages for the owner. **Open on 23 Dec (20):**

| Pull request | What it does |
| --- | --- |
| **#34** | Moves one test file so the "Guards" check is green for everything after it. **Best merged first** |
| **#32** | Crashes, lost sessions and duplicate posts fixed. Conflicts with #23, #25 and #26, so the order matters |
| **#35** | "I feel unsafe" also alerts DHA staff: "Call 1092 and alert DHA" or "Alert DHA only". Conflicts with #25 in one line |
| **#33** | Crash reports into our own table |
| #19, #20 | Session kept out of backups; smaller release build |
| #25, #26 | Booking time flow; overdue jobs and "Worker did not come" (the database already works this way) |
| #28 | Call the worker while the quote waits |
| #21, #22, #24, #27, #29, #30, #31 | Worker details, My jobs pages, clear error messages, last row above the Android buttons, short-description error, 404 screen |
| #23 | Customer Settings page. Its phone-change part has to come out first (customer numbers stay locked) |
| #9, #15, #17 | Conflict with `main` today |

The ones from #28 on have not been on a phone, and no iOS build was made here.

## 7. Money rules

- Payment is **cash**, between resident and worker; the worker records the amount once.
- **DHA fee:** a percentage of the worker's LABOUR price (with a minimum), taken out of the quote, so the customer pays the quote only; the worker owes it to DHA. It is 0 until staff set it. Customers can never read the fee. No cash recorded: the fee is charged 3 days after completion. Waiving takes away only the unpaid part. Dues are cleared oldest first by confirmed payments; overpayment stays as credit. Suspension is manual. There are no refunds and no late fee.
- **Pause of new quotes while dues are overdue:** built (0142, 0143), OFF by default; the mentor decides ([LATE-CHARGES-PROPOSAL.md](LATE-CHARGES-PROPOSAL.md)).
- The automatic payment-screenshot reader exists but is **OFF** (Shariq, 26 Nov: DHA staff approve by hand). No payment screenshot may leave our own system.

## 8. Owner rulings and standing rules (full list in [DECISIONS.md](DECISIONS.md))

- No Docker; no third-party services for sensitive data or crash reports; no authenticator app; open-source libraries are fine.
- The owner sends messages to Shariq; the assistant only drafts them.
- Production and Apple Store items come later. No Apple Developer account yet, so no signed iOS build and no iOS push.
- Never run `npm audit fix` ([MVP-READINESS.md](MVP-READINESS.md), 22 Dec part).
- Replies in simple English; Shariq messages as short plain paragraphs.

## 9. Tests and checks (23 Dec)

pgTAP 99 files on TEST; worker 542; admin 294; safety guards 68; Edge Functions 73 (`send-push` 25, `admin-password-reset` 17, `admin-2fa` 15, `admin-signin-ticket` 11, `storage-cleanup` 5); screenshot reader 53 (OFF); customer jobs module 231 (pull request #35). CI runs all of them except the customer module. The full journey on two phones is [E2E-TEST-CHECKLIST.md](E2E-TEST-CHECKLIST.md), **not yet run end to end**.

## 10. What is open

1. **Shariq:** review and merge, in the order of section 6.
2. **Owner:** what should staff do instead of phoning a customer who alerted DHA without a call? May the file cleanup be switched on again (ask from 25 Dec, after two night runs)?
3. **Phone tests:** a new worker build from 1 Jan 2027, then the checklists in [WORKER-APP.md](WORKER-APP.md) (last sections) and the end-to-end script.
4. **Mentor:** may the quote pause be switched on?
5. **Before real users:** the production project, backups with a real restore test, Twilio, keys and a custom domain: [MVP-READINESS.md](MVP-READINESS.md), checklist of 22 Dec. **Not production-ready today.**
6. Everything smaller: [OPEN-QUESTIONS.md](OPEN-QUESTIONS.md).

## 11. Security

[SECURITY.md](SECURITY.md) is the full record. In short: a permanent test proves that one user cannot reach another user's data (`tenant_isolation`), a second one watches every right of the app roles (`privilege_guard`), the CNIC is masked for staff and swept for leaks (`cnic_exposure`), payment screenshots and filed bills cannot be deleted by the apps, and the git history has no secrets. `npm audit` shows 16 advisories, almost all in build tools.
