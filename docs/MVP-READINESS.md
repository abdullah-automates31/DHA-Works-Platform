# MVP readiness checklist (19 Nov 2026)

One list per product, plus the shared backend. `[x]` = done and checked, `[ ]` = still to do, `[?]` = believed done but not proven by us.
Owner tags: **Owner** = Abdullah, **Claude** = work I can do (some need approval first), **Shariq** = customer app repository.
Sources: docs/OPEN-QUESTIONS.md (go-live sections), docs/ADMIN-PORTAL.md, docs/WORKER-APP.md, `npm run safety:prod-ready`, open customer pull requests on 19 Nov.

Done means the MVP can go to real residents and workers, not only to the pilot team. Items marked (pilot) can wait until after a small DHA-only pilot.

## 0. Shared backend (Supabase), blocks all three
- [ ] **Production Supabase project** (own secrets, same region as the admin portal's Vercel functions, Dublin) with the migrations applied. Owner creates it, Claude prepares the push list. No production project exists today; everything runs on free-tier DEV with fake data.
- [ ] **Paid plan with backups** and a restore test. Owner.
- [ ] **Twilio Verify** switched on (limits wrong phone codes to 5 per code). `safety:prod-ready` lists it as a blocker. Owner.
- [?] WhatsApp sign-in code reaches a real phone from the production project. Owner.
- [ ] Session limits on the Supabase plan (`safety:prod-ready` blocker NO_SESSION_LIMIT; the admin portal's "stay signed in" choice is separate and is the owner's decision).
- [ ] Decide the Supabase CAPTCHA setting. It is off on purpose (it would block the mobile apps; the admin portal checks Turnstile on its own server). Owner decision, then record it so `safety:prod-ready` stops flagging it.
- [ ] Rotate the exposed old Brevo mail key and the Expo token. Owner.
- [ ] Decide whether the GitHub repository stays public (history was scanned for secrets earlier; two phone numbers remain in old commits). Owner.
- [ ] Edge Functions deployed to production: `admin-2fa` (secrets `ADMIN_MAIL_API_KEY`, `ADMIN_MAIL_FROM`) and `send-push` (current version). Claude, on approval.
- [ ] Scheduled jobs (`dw-*`) running on production and checked in System status. Claude.
- [ ] Error alerts and uptime monitoring for the backend. Not seen in the docs. Claude proposes, Owner picks a service.
- [ ] (pilot) iOS push: Apple Developer account, APNs key in Firebase, `GoogleService-Info.plist` for both apps, iOS client sends an FCM token. Owner and Shariq.

## 1. Admin portal (apps/admin, Vercel)
Built and deployed: sign-in (password, Turnstile, emailed code), dashboard, workers and residents verification, jobs, reports, reviews, users, helpline log, Settings v2 (rules, audit log, system status, admin accounts, sign-out others), invites.
- [x] Typecheck, lint, unit tests (104), database tests (1,741), production build, Vercel and CI green.
- [x] Server work is fast: 20 to 80 ms per page and 1 to 4 database calls per click (measured 19 Nov, local).
- [ ] **Point the portal at the production Supabase project** (Vercel settings: URL, anon key) and re-test sign-in. Owner and Claude.
- [ ] **Prove one real emailed sign-in code on the live site** and confirm `ADMIN_MAIL_FROM` is a verified Brevo sender. Owner signs in, Claude checks the logs.
- [ ] Add the Supabase redirect URL for the final portal address. Owner.
- [ ] **Custom domain** (Chrome flagged the vercel.app address as "deceptive"). Owner buys, Claude configures.
- [ ] Decide invite emails: today the link is shown once on screen and is lost if the page is closed. Owner decides, Claude builds.
- [ ] Check the desktop two-column Settings layout and all pages below about 1000 px wide. Owner or Claude.
- [ ] Check documents and voice notes from real uploads. Owner.
- [ ] Navigation speed on the live site: cold page functions cost about 1.5 to 1.8 s on Vercel Hobby (measured 19 Nov on public pages). Decide on page reuse, fewer prefetches, or Vercel Pro. Owner decides.
- [ ] (pilot) Staff roles (one admin role today; deferred by the owner).
- [ ] (pilot) Phase 2 controls: maintenance mode, force update, announcements, feature flags, Terms and Privacy links (need the apps to read them first).
- [ ] (pilot) Small audit findings: duplicate "view" audit rows on reload; no timeout on the portal's own database calls.

## 2. Worker app (apps/worker, Android first)
Built: all screens, claim-and-quote flow, busy-worker flow (0057/0058), job reminders, call buttons, Settings page (0065, 0066, by the other session).
- [x] Unit tests (267) and database tests for every rule.
- [ ] **A current build on a phone.** Local Android builds fail (half-installed NDK); cloud builds queue on the free plan; the last phone build is old. Owner and Claude.
- [ ] **Walk docs/TEST-PLAN.md on a real phone**, including: busy-worker popup, report tracking, verification reasons, Customer details and call, Settings page. Several of these have never been run on a phone. Owner.
- [ ] Run one full job end to end with the customer app: post, quote, accept, start, material bill, complete, cash recorded, review. Owner, Claude, Shariq.
- [ ] Production build variant pointed at the production backend; store listing, privacy policy and data-safety form for the Play Store. Owner and Claude.
- [ ] Push notifications arrive with the app closed (re-prove after the first real job). Owner.
- [ ] Documents and voice notes upload from a real phone to the production buckets. Owner.
- [ ] Decide the open rules: 30 minutes to answer a busy-worker request, whether starting a second job stays refused, 1-hour reminder wording. Owner.
- [ ] (pilot) Not built: app lock, screenshot blocking, certificate pinning, root detection.
- [ ] (pilot) iOS build (blocked by the Apple items in section 0).

## 3. Customer app (Shariq's Kotlin repository, pull requests only)
Open pull requests on 19 Nov: #9 dev and prod builds, #15 no sign-in flash, #17 busy worker finish time (**do not merge**, its rule was replaced), #19 keep the sign-in session out of backups, #20 shrink and obfuscate the release build. #14, #16 and #18 are no longer open; check they were merged.
- [ ] Merge or close each open pull request; close #17. Shariq.
- [ ] **Run it on a phone.** PR #18 (one visiting time, Call button, worker profile) has never been run on one. Shariq and Owner.
- [ ] Customer picks a date and one visiting time when posting a job (decision 17 Nov, migration 0059). Shariq.
- [ ] Show the busy worker's finish estimate on the quote (`busy_eta_minutes`). Needs a change in Shariq's repository.
- [ ] Handle the notice types: `report_received`, `report_in_review`, `report_resolved`, `account_suspended`, `account_reactivated`, and the `verification_decided` reason. Show My reports (`my_reports`). Shariq.
- [ ] Production build pointed at the production backend; Play Store listing, privacy policy, data-safety form. Shariq and Owner.
- [ ] Customer config comes only from `scripts/secrets/pull.sh` (Infisical); owner's access to the Infisical project was a 403 earlier: confirm it works.
- [ ] (pilot) iOS app (blocked by the Apple items in section 0).

## Suggested order
1. Production Supabase project, plan, backups, Twilio Verify (section 0).
2. One real emailed admin code, then switch the admin portal to production.
3. Current phone builds of both apps; one full job end to end.
4. Custom domain, monitoring, store listings.
5. Everything marked (pilot).

## Progress update, 20 Nov 2026

- [x] Admin Forgot password with emailed code, limits, audit and session kill (0068); first sign-in after a reset skips the code once (0069). Live on the portal; the owner saw the reset work.
- [x] Eye (show/hide) button on every password box in the portal.
- [x] Admin takeover paths through Supabase recover and magic links closed in the database.
- [x] Worker app My jobs: cards open the job screen, no buttons (needs a new phone build to see it).
- [x] Tests no longer need Docker: hosted test project, 47 pgTAP files (1,940 assertions) and three attack drills pass.
- [ ] Each admin turns on 2-Step Verification for their email (the safety guide is written, not yet shared). Owner.
- [ ] Production Supabase project, paid plan, Twilio Verify and the other items in section 0 are unchanged.

## Progress update, 21 Nov 2026 (demo week)

- [x] One-week plan and demo script written: [DEMO-SCRIPT.md](DEMO-SCRIPT.md) (devices, clean demo data, 9-step story, checklists, limits, E2E bug log).
- [x] Customer app: PRs #14, #16 and #18 merged by Shariq. #17 (busy worker's time) still open; rebased copy kept locally (OPEN-QUESTIONS 21 Nov).
- [x] Worker app: Android keyboard lift on every form, "Within X km" dropdown with 2 km, tests 328.
- [x] Admin portal: global search, 12-row activity list, `server-only` guard (monorepo), CI pinned. Audit found no new defects.
- [ ] **iPhone demo without an Apple account:** worker in Expo Go, customer from Shariq's Mac; no iOS push. Apple account next month.
- [ ] Clean production or demo Supabase project, seeded with [DEMO] data (DEMO-SCRIPT section 2).
- [ ] Per-IP rate limit on sign-in (Vercel firewall rule).
- [ ] Forgot password proven on the live site; keyboard on Report/Support settled.

### Running costs (estimates, 21 Nov 2026; check current prices before budgeting)

Only Supabase Pro ($25 a month) and the Apple fee ($99 a year) come from our own docs; the rest are rough public prices. Rupees at about Rs 280 per dollar.

| Item | Cost | Notes |
|---|---|---|
| Supabase Pro (production project) | about $25 a month | daily backups, session limits |
| Backup storage outside Supabase | about $5 a month | decided 27 Oct |
| Vercel Pro (optional) | about $20 a month | Hobby is slow on cold pages; commercial use expects a paid plan |
| Google Play developer account | about $25 once | |
| Custom domain | about $12 a year | removes the Chrome "deceptive site" warning |
| Apple Developer Program | $99 a year | next month; iOS builds and iOS push |
| Twilio WhatsApp / SMS codes | **unknown** | per message; depends on the Pakistan rate and the number of sign-ins |

Monthly: about $30 lean (Rs 8,400) or $50 comfortable (Rs 14,000). Year one, excluding Twilio: lean Android only about $397 (Rs 111,000); lean with iPhone about $496 (Rs 139,000); comfortable Android only about $637 (Rs 178,000); comfortable with iPhone about $736 (Rs 206,000). Today (development and demo) everything runs on free tiers, so about $0.

## Production-readiness audit, 3 Dec 2026 (production and Apple items set aside by the owner)

Verdict: not ready for production; no confirmed crash bug. Remaining non-production items:

- [ ] Full job cycle on both phones (post, quote, accept, start, bill, complete, cash, review). **Owner + Claude** (needs the Moto connected). **Step-by-step script written 3 Dec: docs/E2E-TEST-CHECKLIST.md** (both apps plus the admin portal, 9 parts)
- [ ] New worker screens (Worker ID, Ratings and reviews, Close my account; Profile strength was removed 3 Dec) and the 2 Dec changes seen on a phone. **Owner + Claude**
- [ ] Customer push delivery, incl. `bill_attached`. **Owner + Claude**
- [ ] Hard cases: denied camera/microphone/notification permission, flight mode, slow network, expired session in use, app killed mid-upload, large text. **Owner + Claude**
- [x] Worker app error screen with Restart (code done 3 Dec, dev affdf59; waiting for EAS build e0b89703 to see it on a phone). **Claude**
- [x] Crash logging: own Supabase table (owner, 18 Dec; migration 0126), read in Settings > Crash reports. Customer app: pull request #33 waits for **Shariq**
- [x] Worker app missing-config screen instead of a silent failure (3 Dec, affdf59). **Claude**
- [x] Explain the slow pgTAP `lifecycle_edges` (987 s): not reproduced on 3 Dec (alone 7 s, all 61 files pass); a one-off stall. **Claude**
- [ ] Customer PRs #19, #20 (security), #25, #26 (database already ahead), #21 to #24 reviewed and merged. **Shariq**
- [ ] Amount and text limits confirmed. **Shariq**
- [ ] Customer time picker hours and `bill_attached` display (OPEN-QUESTIONS 36, 37). **Shariq**

Set aside for later: production Supabase project and EAS production variables (empty on 3 Dec), PROD_ keys for the customer app, Twilio Verify, CAPTCHA, session limits, removing the DEV test OTPs, release builds and signing, Play Store, iPhone and Apple account.


## Security audit, 5 Dec 2026

- **Data isolation is proved, not assumed:** the permanent test `supabase/tests/tenant_isolation.test.sql` (docs/SECURITY.md section 22) shows that a stranger cannot read or change another user's data and that every `admin_*` function refuses a resident and a worker. No hole was found; the git history has no secrets; `npm audit` is 0.
- **CHANGED 6 Dec 2026: the owner replaced this with a 2-day sign-in limit (migration 0110); the text below is history.** **A verified admin session lasts until sign-out** (owner rule, reaffirmed 5 Dec 2026; migration 0097 removes the short-lived 12-hour limit of 0095) and file names are guarded in storage (0096).
- **Still not production-ready** (unchanged by the audit): `npm run safety:prod-ready` lists CAPTCHA, Twilio Verify and session limits for the production Supabase project; the owner items in OPEN-QUESTIONS 41 to 47 (key rotation, password floor, public repository, deploy of the two functions, optional revoke migration 0100) are open; the customer app was not tested.

## Production go-live checklist, 22 Dec 2026

State today: **not ready for real users.** There is no production Supabase project. `npm run safety:prod-ready` lists 4 blockers: `NO_CAPTCHA`, `NO_TWILIO_VERIFY`, `WEAK_PASSWORD` (new check: the shared minimum is 6) and `NO_SESSION_LIMIT`. Vendor facts below were read in the Supabase and Twilio documentation on 22 Dec 2026; check prices again before paying.

Do the steps in this order. **Owner** = Abdullah, **Claude** = after the owner's yes for that step.

**1. Production Supabase project**
- [ ] Create a new project on the **Pro** plan, region Dublin (same as the Vercel functions). Never reuse DEV or TEST. **Owner**
- [ ] Turn 2-factor sign-in on for the Supabase, Vercel, GitHub, Twilio, Firebase and Brevo logins. **Owner**
- [ ] Apply every migration, then run `node scripts/audit/check-db-parity.cjs` (a `--prod` target has to be added with the new project's id) against a TEST snapshot: no finding, no difference. **Claude**
- [ ] No fake data, no DEV test sign-in codes (`safety:supabase` refuses them in the file; check the dashboard list by eye). **Owner + Claude**

**2. Backups and a restore that was really tried**
- [ ] Choose: daily backups (Pro keeps 7 days; up to a day of work can be lost) or point-in-time recovery (paid extra, 100 USD a month for 7 days on 22 Dec; it replaces the daily backups). Daily backups are enough for a pilot. **Owner**
- [ ] **Restore test before the first real user:** restore a backup into a NEW project, run the parity check on it, compare the row counts of `profiles`, `jobs`, `quotes`, `worker_dues`, `dues_payments` and `audit_log`, sign in once, write down how long it took, delete the copy. Repeat every 3 months. A restore over the live project replaces its data. **Owner + Claude**
- [ ] **Supabase backups do not contain the stored files** (CNIC, bills, payment screenshots). Nightly job on a computer we control: list the 5 buckets, download new files, encrypt them on that computer (for example `age` or `restic`), copy them to storage of another provider. The provider sees only encrypted files. Keep the key in two places, never next to the backup. Restore 10 random files as the test. **Not built.** **Owner picks the computer and storage, Claude builds it**
- [ ] CNIC pictures in a backup are still personal data: decide how long copies are kept. **Owner**

**3. Sign-in codes by phone (Twilio Verify)**
- [ ] Create a Verify service and switch `auth.sms.twilio_verify` on in the production project. It allows 5 wrong guesses per code. **Owner**
- [ ] WhatsApp needs our own WhatsApp sender and Meta's business check (Twilio says 1 to 2 weeks on average): start this first. **Owner**
- [ ] **Code-sending fraud ("SMS pumping"), while the CAPTCHA is off:** in Verify, Fraud and Geo Permissions, allow **Pakistan only**; Fraud Guard on, level Standard (it protects SMS only, not voice; keep the voice channel off). **Owner**
- [ ] Spending limit: prepaid balance with **auto-recharge off** and a small balance, plus a Twilio usage alert per day. When the balance is gone nobody can sign in by phone, so set the alert well before that. **Owner**
- [ ] Supabase limits: at most one code per number per 60 seconds (in the file), and an hourly project limit for sent SMS (30 in the file; raise it to the expected pilot size, not to "unlimited"). **Owner + Claude**
- [ ] CAPTCHA: Supabase's switch covers the whole project, so both apps must send a token before it can be turned on. Pilot: leave it off with the limits above and write that decision down. Public launch: add it to both apps first. **Owner decides**

**4. Sign-in settings and addresses**
- [ ] Minimum password length 12, and leaked-password protection on (Pro). The minimum is shared with customers who use a password: tell Shariq first, the customer app must show the same rule. **Owner + Shariq**
- [ ] Session limits: staff already sign in again every 2 days (enforced in the database). A project-wide limit would also sign workers and customers out; recommended: do not set it and record that `NO_SESSION_LIMIT` is accepted. **Owner decides**
- [ ] Custom domain for the portal, then the Supabase site address, redirect addresses and the Turnstile host name all changed to it. **Owner buys, Claude checks**

**5. Keys and Edge Functions**
- [ ] New keys made for production; nothing copied from DEV. Rotate the old Brevo key and the Expo token; restrict the Firebase key to the two app ids. **Owner**
- [ ] Function secrets: `ADMIN_MAIL_API_KEY`, `ADMIN_MAIL_FROM`, `TURNSTILE_SECRET_KEY`, `FIREBASE_SERVICE_ACCOUNT`. Vault: `push_function_url` and `push_webhook_secret` (and the same secret as the `PUSH_WEBHOOK_SECRET` function secret). Leave `reader_url` and `reader_secret` empty (the screenshot reader stays off). **Owner types them**
- [ ] Deploy `admin-2fa`, `admin-password-reset`, `admin-signin-ticket`, `send-push` (and `storage-cleanup`, only if the file cleanup is wanted there; its switch starts OFF). Then enable the Custom Access Token hook, and only after one portal sign-in worked without it (docs/ADMIN-SIGNIN-TICKET-PLAN.md). **Claude, hook by the owner**
- [ ] Vercel: production address and keys, `ADMIN_SIGNIN_TICKETS=on`. **Owner**

**6. First-day check**
- [ ] Settings > System status: every `dw-*` job "Succeeded", push queue "Nothing waiting", no crash reports.
- [ ] One full job on two real phones (docs/E2E-TEST-CHECKLIST.md), with a push seen on each.
- [ ] `node scripts/audit/anon-probe.cjs <env file>`: no finding.
- [ ] Somebody opens System status every morning. Nothing sends an alert by itself yet.

**What the 22 Dec check of the Edge Functions found**
- `supabase-js` is pinned to 2.118.0 in all four. Mail and Turnstile calls already had time limits.
- `send-push` had none on its two calls to Google: fixed (10 seconds) and deployed on DEV the same evening (version 17).
- Limits: emailed code 1 a minute and 5 an hour, 5 wrong tries; password reset the same; sign-in ticket 20 an hour per address. `send-push` accepts only calls with the shared secret.
- CI ran the tests of only two functions; now all four.

**`npm audit` on 22 Dec 2026 (the "0" in the 5 Dec part above is out of date)**
- **23 Dec: 16 left: 12 high, 3 moderate, 1 low, 0 critical** (17 before; `semver` 6.3.1 to 6.3.2 and 7.8.5 to 7.8.6 fixed in the lockfile only).
- **Do not run `npm audit fix`, not even without `--force`:** it moves 12 Expo packages and adds React Native 0.88 tools next to ours. `--force` would install Expo 46.
- All 12 high ones are one chain in the Expo build tools (`plist`, `simple-plist`, `xcode`, `@expo/config-plugins`), which run while building, not in the installed app. No Expo version fixes it today: SDK 58 and the coming 59 still use `xcode` 4, which uses `simple-plist` 1, which uses `plist` 3 (fixed from 5.0.1). Wait for `simple-plist` or `xcode`, then take the matching Expo update.
- The rest: `css-what`/`css-select` through `react-native-svg` (the only chain inside the installed app; its newest version 15.16.2 still has it) and `minimatch` 11 (low; lint and Expo fingerprint tools). Recheck before go-live.

### Customer app crash logging: customer pull request #33 (23 Dec 2026, waits for Shariq; not tried on a phone, iOS not built)
- The database side is live on DEV: `log_client_error(p_app, p_kind, p_message, p_stack, p_route, p_version, p_platform, p_variant)`. Send `p_app = 'customer'` and `p_kind` = `render`, `js` or `fatal` (for Kotlin: `fatal` for a crash, `js` for a caught error).
- One small class in the core module. `Thread.setDefaultUncaughtExceptionHandler` saves the error in private storage and then calls the earlier handler; send it at the next start once the person is signed in. iOS needs its own hook (`setUnhandledExceptionHook`).
- Never send names, phone numbers, addresses, CNIC, tokens or request bodies. Cut the message to 500 and the stack to 4,000 characters.
- Never show or retry a failed report. The database skips repeats (same message within 10 minutes, more than 30 an hour) and answers false.
- Off in debug builds. Tests: text is cut, nothing is sent when signed out, a failure stays silent. No other service (owner's rule).

## State on 23 Dec 2026, in one look

| Part | Ready for real users? | What is missing |
| --- | --- | --- |
| Database | Rules and tests: yes. Project: **no** | A production project, backups with a restore that was tried, the settings of the 22 Dec checklist |
| Worker app | **No** | A build with everything since 7 Dec (from 1 Jan 2027), the phone checks, the store listing |
| Admin portal | Works on DEV | Own domain, production keys, one confirmed sign-in with the ticket switched on |
| Customer app | **No** | 20 open pull requests (#34, then #32, first), then a phone test |
| The whole journey | **No** | [E2E-TEST-CHECKLIST.md](E2E-TEST-CHECKLIST.md) was never run from start to end |

New since the lists above: three rules work with built-in values until another one is saved: `cash_missing_fee_days` 3 (Settings, DHA fee and dues), `worker_contact_days` 7 and `worker_max_open_quotes` 5 (no screen yet). Read them and the DHA fee once before the first real job. The switches `overdue_dues_pause_quotes` and `storage_orphan_cleanup_enabled` start OFF in a new project.
