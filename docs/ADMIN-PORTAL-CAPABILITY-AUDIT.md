# DHA Works admin portal: verified capability audit (5 Dec 2026)

> **A record of 5 Dec 2026, not today's state (note of 23 Dec 2026).** Built since: 2-day sign-in (so "lasts until sign-out" is no longer true), Analytics with exports, worker verification with document checks and HQ visits, Cancellations in the menu, quick search, crash reports, system health. Today: [PROJECT-OVERVIEW.md](PROJECT-OVERVIEW.md) section 5.

Read-only audit. Nothing in the application, the migrations, the DEV database or the settings was changed. No test records were created, nothing was deployed, committed or pushed. The only file written is this one.

**How to read the evidence.** Two kinds of evidence are kept apart on purpose:

- **Code** = I read the migration, the database function, the portal component or the test file. This shows what the system is built to do. It does not prove it works on the live site.
- **Live DEV** = I opened the page in the owner's signed-in Chrome on the live portal (https://dhaworks-admin-portal.vercel.app, hosted DEV data, fake test records) and read what was on screen. Pages were only opened and read. No button was pressed, no form was submitted.
- **Tests** = the test file exists and covers the feature. **The tests were not re-run for this audit.** The last full run was on 5 Dec 2026 (pgTAP 65 files on the hosted TEST project, admin portal 160 tests); the two newest migrations (0102, 0103) were run by the session that wrote them (subset of files). Treat test evidence as "a test exists", not "it passed today".

**Classification** (exactly one per feature): BUILT, PARTIALLY BUILT, MISSING, NOT VERIFIED. A route or a column existing was not accepted as "built" on its own. A feature that exists but has never been seen on the live site is still BUILT only if code and a test support it; otherwise it is NOT VERIFIED.

**Business rules used as given and not changed:** report statuses `new / in_review / resolved`; report outcomes `no_action / warning / suspend`; quote statuses `sent / accepted / rejected / not_selected / withdrawn / expired`; one admin role; no GPS in the MVP; reviews are stars only; the DHA fee is never shown to customers; an admin sign-in lasts until sign-out (no expiry, no idle logout, no step-up code); a closed job cannot be reopened; suspending a worker flags their live jobs and never cancels them.

---

## 1. Executive summary

The portal is a real operations tool, not a mock-up. Staff can already do the daily work without a developer: verify workers and residents, follow a job from posting to cash, decide cancellation requests, cancel or replace a worker on a job, investigate and resolve reports, confirm or reject dues payments, record office cash, waive a due, suspend and reactivate people, change the business rules and read the audit log. All of that is backed by database functions that check the caller, write an audit row, and have pgTAP tests.

What is **not** there: a scheduling calendar, notification monitoring or announcements, a support desk (there is a helpline log and a worker-requests inbox, not tickets), CSV exports, trend charts and analytics, search by payment transaction ID, an overdue indicator on the job page, a pre-set list of "waiting for response"-type report stages, partial waivers, and automatic suspension for unpaid dues (by decision, suspension is manual).

Things the owner should know (details in the sections below):

1. **Dashboard date filters are in the database but not on the live portal.** Migration 0103 is applied on DEV (the migration list matches the repo) and adds Yesterday, This month, Last month and a custom range. The live dashboard still shows only Today, 7 days, 30 days, 90 days. The portal change is in the monorepo (`f1039e1`) and uncommitted in the standalone portal folder, so Vercel has not got it yet.
2. **Readable person codes already exist** (worker `W-2001`, resident `R-2001`, migration 0089, owner decision 1 Dec). The line in `docs/OPEN-QUESTIONS.md` item 34 that called them an open decision was out of date and was corrected on 5 Dec (documentation only). The format `DW-W-0001` from the outside blueprint does not exist. This audit does not invent any ID format.
3. **Suspending a worker flags only scheduled and in-progress jobs that have an accepted quote**, and reactivating the worker does **not** clear those flags (staff clear each job with "Resume"). Neither is wrong, but the blueprint's "flag live jobs" wording is broader than what the code does.
4. **The screenshot reader for dues is OFF** (Shariq, 26 Nov). Payment checking is manual. Nothing in the portal uses OCR today.
5. **Nothing here proves a push reached a phone.** `notifications.push_sent_at` means Firebase accepted the message. There are no delivery receipts anywhere.
6. Quote revisions exist on the worker side (`revise_quote`, `quotes.price_revisions`) although the outside blueprint says they are not in the MVP. That is a rule question for the owner, not something this audit changes.

Counts: of the 54 rows in the capability matrix below, **37 are BUILT, 7 PARTIALLY BUILT, 10 MISSING and 0 NOT VERIFIED**. "BUILT" here means code and a test support it; section 10 lists the BUILT rows that were **not seen on the live portal** in this audit, so read those as built-by-code, not live-proven.

---

## 2. What was inspected

- **Portal routes (monorepo `apps/admin/src/app`):** `/dashboard`, `/workers` and `/workers/[id]` (verification review), `/residents` and `/residents/[id]` (verification review), `/users` and `/users/[id]` (accounts), `/jobs`, `/jobs/[id]`, `/jobs/cancellations`, `/reports`, `/reports/[id]`, `/dues`, `/reviews`, `/requests`, `/helpline`, `/settings`, `/search`, `/confirm`, `/avatar`, and the sign-in pages (`/signin`, `/signin/code`, `/signin/forgot`, `/signin/reset`, `/accept-invite`).
- **Portal code:** `features/{auth,dashboard,dues,helpline,jobs,reports,requests,reviews,search,settings,users,verification}`, `lib/format.ts`, `components/Sidebar.tsx`.
- **Database:** all 105 migration files (searched), the latest definition of about 45 `admin_*` functions (read in full or in the relevant part), the enums (`job_status`, `quote_status`, `report_status`, `report_action`, `report_kind`, `cancellation_status`, `verification_status`, `account_status`, `user_role`), `private.dha_fee`, the audit-log immutability trigger, the cron jobs, `private.rule_registry`.
- **Tests (file level):** `supabase/tests/*.test.sql` (about 65 files; the ones that matter here are named per row), 22 admin portal test files, the three Edge Function test suites, `scripts/admin-session-rule.test.mjs`.
- **Edge Functions:** `admin-2fa`, `admin-password-reset`, `send-push` (file lists and test files only; the code of `send-push` was reviewed earlier in this project).
- **Docs:** `docs/ADMIN-PORTAL.md`, `docs/ADMIN-PORTAL-AUDIT-CHECKLIST.md` (written earlier today by the other Claude session, verified live that day), `docs/DECISIONS.md`, `docs/OPEN-QUESTIONS.md`, `CLAUDE.md`.
- **DEV state:** `supabase migration list --linked` (read-only): every local migration through 0103 is applied remotely.
- **Live DEV pages opened and read:** dashboard, jobs list, job page DW-2806, worker page W-2001 (SYED ABDULLAH ALI), reports (All), settings (landing), dues. Details per row.
- **Not inspected (deliberately):** the customer app's code (Shariq's repository; it was not opened in this audit), the screenshot-reader service internals, the Vercel project settings.

---

## 3. Verified capability matrix

Legend for the "Live DEV" column: **Seen** = read on screen today; **Peer** = the other Claude session read it on screen earlier today (recorded in `docs/ADMIN-PORTAL-AUDIT-CHECKLIST.md`), not re-checked by me; **No** = not opened.

### 3.1 Dashboard

| # | Feature | Status | Route / component | Database | Tests | Live DEV | Remaining gaps / dependencies |
|---|---|---|---|---|---|---|---|
| 1 | Needs attention list (stuck, cancellation requests, reports, applications, suspended worker with live jobs, overdue), urgent first, links to the record | BUILT | `/dashboard` | `admin_dashboard` (0063, 0094, 0101, 0103) | `admin_dashboard*.test.sql`, `dashboard.test.ts` | Seen: 13 items (12 stuck jobs, 1 cancellation request) | No assignee, no sort control. "Overdue" items are left out on purpose when the job is already stuck, has a cancellation request or an open report, so a job is listed once |
| 2 | Jobs by stage, Today's operations, upcoming schedule (next 8 visits), DHA fee tiles | BUILT | `/dashboard` | `admin_dashboard` (0094) | `admin_dashboard_v3.test.sql` | Seen: 23 scheduled, 2 in progress, 56 expired, upcoming list, fee tiles | The upcoming list shows 8 of 14; the rest are in Jobs |
| 3 | Recent activity (new people, jobs, reports, cancellation requests, stuck flags, staff cancellations) | BUILT | `/dashboard` | `admin_dashboard` (0101) | `admin_dashboard_activity.test.sql` | Seen: "Job cancelled by staff DW-2807", "Cancellation requested", "Job flagged as stuck" | |
| 4 | Period filter Today / 7 / 30 / 90 days | BUILT | `/dashboard` | `admin_dashboard(p_range)` | `admin_dashboard.test.sql` | Seen (the four buttons) | |
| 5 | Period filter Yesterday / This month / Last month / Custom range | PARTIALLY BUILT | database only so far | `admin_dashboard` (0103, applied on DEV) | `admin_dashboard_ranges.test.sql` | Seen: the live portal shows only the four buttons above | Portal change is in the monorepo (`f1039e1`) and uncommitted in the standalone folder: **not deployed**. Needs the owner's go for a push to standalone `main` |
| 6 | Total-population cards (total workers, approved, suspended, total residents) | MISSING | n/a | counts exist in `admin_users_counts` (used on `/users`) | n/a | Seen: dashboard has no such cards | The numbers are on the Users page tabs instead |
| 7 | Trend charts (jobs over time, cancellations, fees) | MISSING | n/a | n/a | n/a | Seen: numbers only | |

### 3.2 People

| # | Feature | Status | Route / component | Database | Tests | Live DEV | Remaining gaps / dependencies |
|---|---|---|---|---|---|---|---|
| 8 | Worker list with search (name, phone, CNIC, code `W-2001`) and filters All / Active / Suspended / Closed by worker / With open reports / phase | BUILT | `/users` | `admin_users_list` (0090) | `person_codes.test.sql`, `admin_view_audit_and_search.test.sql` | Peer (columns and filters); code | Not filterable by pending dues, active jobs, category or registration date. No Dues or registered-date column |
| 9 | Worker person page: Overview, Reviews, Dues tabs; recent jobs; CNIC masked; documents with 5-minute links, opening is audited; staff notes; send a message | BUILT | `/users/[id]` | `admin_user_detail`, `admin_person_code`, `admin_add_staff_note`, `admin_send_message` | `admin_operations.test.sql`, `person_codes.test.sql` | Seen on W-2001: all of those, "Past suspensions 4", dues summary (7 paid, 1 owed Rs 50) | No Jobs, Reports or Activity tab. The reports about the person are not listed on the page (only a count). Past suspensions are a count, not a list |
| 10 | Worker registration and verification (Approve, Ask for changes, Visit HQ, Reject, reopen a rejected applicant, reasons, checklist) | BUILT | `/workers`, `/workers/[id]`, `/residents`, `/residents/[id]` | `admin_decide_verification`, `admin_verification_queue/detail/counts`, `admin_reopen_rejected`; enum `incomplete, pending, approved, needs_changes, visit_hq, rejected` | `admin_verification.test.sql`, `admin_reopen_rejected.test.sql` | Seen only indirectly (dashboard: 0 workers and 0 residents waiting). Peer opened the review page | There is no separate "under review" status: a case is `pending` until a decision. Approved does not stop later suspension (verification and account status are separate, as the blueprint says) |
| 11 | Suspend a person with reason and optional days (1 to 365), see their live jobs first, person is signed out and told the reason | BUILT | `/users/[id]` (Account) | `admin_set_account_status` (0053), `admin_worker_live_jobs` (0102) | `report_tracking.test.sql`, `admin_job_money.test.sql` (0102) | Seen: the Suspend box is on the page and lists "22 live jobs will be flagged for staff" with job links (collapsed, not submitted) | See row 12 |
| 12 | Live jobs are flagged for staff, never auto-cancelled | PARTIALLY BUILT | job page, dashboard | `admin_set_account_status`: sets `jobs.under_review_reason = 'worker_suspended'` | `report_tracking.test.sql` | Not triggered (would change data) | Only jobs in `scheduled` or `in_progress` with an accepted quote by that worker are flagged, not quoted or interested ones. **Reactivation does not clear the flags**; staff clear each job with "Resume" |
| 13 | Timed suspensions lift themselves | BUILT | n/a | `private.lift_expired_suspensions`, cron `dw-lift-suspensions` (every 10 minutes) | `report_tracking.test.sql` | No | |
| 14 | Reactivate a person (reason required) | BUILT | `/users/[id]` | `admin_set_account_status(…, false, …)` | `report_tracking.test.sql` | No (the test worker is active) | The suspension reason is cleared from the profile, so the history lives in the audit log. Past complaints and dues are not touched |
| 15 | Resident list and person page (same screens as workers, role tab "Residents") | PARTIALLY BUILT | `/users?role=resident` | `admin_users_list`, `admin_user_detail` | `admin_view_audit_and_search.test.sql` | No (a resident page was not opened today) | List has no job counts for residents (the count column is worker-only) and no filter for repeated cancellations or open jobs. Resident suspend and reactivate use the same function as workers, manual only. Resident-specific page content is NOT VERIFIED live |
| 16 | Readable person codes `W-2001`, `R-2001` | BUILT | search, person page | migration 0089 `profiles.code`, trigger, `admin_person_code` | `person_codes.test.sql` | Seen: "W-2001 · Worker · joined 02 Nov 2026" | The worker app Profile shows the worker's own code (`profile.tsx`, code only, not seen on a phone). Not shown in the customer app (needs a pull request to Shariq's repository). `OPEN-QUESTIONS.md` item 34 was out of date and was corrected on 5 Dec |
| 17 | Worker requests inbox (messages, replacement documents, name and phone changes, account closures) and "Closed by worker" | BUILT | `/requests` | `admin_requests_list/counts/decide/ack/reply`, `admin_deactivation_*` | `worker_requests_and_devices.test.sql`, `worker_closure.test.sql` | No | |

### 3.3 Jobs, quotes, scheduling, cancellation, expiry

| # | Feature | Status | Route / component | Database | Tests | Live DEV | Remaining gaps / dependencies |
|---|---|---|---|---|---|---|---|
| 18 | Jobs list: ten status tabs, stage, phase, category, "Posted today", search | BUILT | `/jobs` | `admin_jobs_list` (0063) | `admin_dashboard.test.sql`, `job_lifecycle.test.sql` | Seen: tabs All 131, Scheduled 23, In progress 2, Cash collected 31, Cancelled 18, Expired 56, plus "Cancellation requests 1" | No date range, worker, resident, visit-date, payment-status or report filter. No payment or report indicator column (only a cancellation flag) |
| 19 | Job page: parties, agreed quote, labour/materials/total, cash record, progress stepper, full timeline (up to 200 events), reports on the job, staff actions | BUILT | `/jobs/[id]` | `admin_job_detail` (0041) | `admin_operations.test.sql` | Seen on DW-2806 | See rows 20 to 23 |
| 20 | DHA fee on the job, all quotes with their fee and state, the job's due | BUILT | `/jobs/[id]` | `admin_job_money` (0102) | `admin_job_money.test.sql` | Seen on DW-2806: fee Rs 620 on labour Rs 3,100, "All quotes (1)", state Accepted | A job with several quotes was not seen (this job has one quote), and the paid, waived and overdue due states were not seen live (unit-tested in `money.test.ts`). The fee column is staff only |
| 21 | Quote statuses | BUILT | `/jobs/[id]` | enum `sent, accepted, rejected, not_selected, withdrawn, expired` | `quote_lock_flow.test.sql`, `worker_quote.test.sql` | Seen: "Accepted" | Interested workers appear only as a count |
| 22 | Time requests and changes (resident asks for another time, worker accepts, counters or declines) | PARTIALLY BUILT | `/jobs/[id]` timeline | table `quote_time_requests`, events `time_change_requested / accepted / countered / declined` (0085) | `quote_time_flow.test.sql` | Not seen (DW-2806 has one event only) | The portal timeline prints the event name (for example "Time change requested") with its date and actor, but **not the times asked for or the reason**. The flow is not shown as a history table. The blueprint's "original, proposed, requested, final time" history is not a screen |
| 23 | Overdue visit indicator | PARTIALLY BUILT | dashboard only | computed by `admin_dashboard` and `private.overdue_visits()` (2 hours after the agreed time) | `admin_dashboard_v3.test.sql`, `worker_audit_items.test.sql` | Seen: "Overdue visits 0" on the dashboard (the 12 late jobs are shown as Stuck instead) | The **job page and the jobs list show no overdue badge** (the job page shows a "looks stuck" notice). Overdue is a computed idea, not a stored status |
| 24 | Stuck jobs | BUILT | dashboard, job page | `stuck_since / stuck_reason`, hourly sweep, rules `stuck_scheduled_hours`, `stuck_in_progress_hours`, `stuck_cash_hours` | `lifecycle_edges.test.sql` | Seen: "This job looks stuck (scheduled_not_started) since 12 h ago" | |
| 25 | Cancellation workflow (pending, approved, declined, withdrawn), staff decides with a note the requester sees | BUILT | `/jobs/cancellations` | `admin_cancellations_list`, `admin_decide_cancellation`; enum `cancellation_status` | `admin_operations.test.sql`, `worker_cash_cancel.test.sql` | Seen: "Cancellation requests 1" tab, and the request on the dashboard (DW-2859). The queue page itself was not opened | The portal's buttons are Approve and Decline; "withdrawn" is done by the requester in the app |
| 26 | Staff actions on a job: cancel with reason, replace the worker, resume a flagged job | BUILT | `/jobs/[id]` | `admin_cancel_job`, `admin_job_replace_worker`, `admin_job_resume` | `admin_operations.test.sql`, `replace_worker_profile.test.sql` | Seen: the buttons are on the page (not pressed) | A paid job cannot be cancelled. Closed jobs cannot be reopened (rule kept) |
| 27 | Open jobs expire (default 24 hours, rule 6 to 168), reminder (default 20 hours), scheduled jobs close after N days without a visit (default 0 = never, 1 to 30), protected while a cancellation request or open report exists | BUILT | Settings > Jobs and booking | `sweep_expired_jobs` (hourly `dw-hourly-sweeps`), `private.close_unvisited_jobs` (cron `dw-close-unvisited`), rules `job_expiry_hours`, `job_expiry_reminder_hours`, `visit_auto_close_days` | `unvisited_jobs.test.sql`, `job_reminder_sweep.test.sql`, `lifecycle_edges.test.sql` | Seen: 56 expired jobs counted on the dashboard | The expiry reason and the previous status on the job page were **not checked on an expired job**: NOT VERIFIED live. Staff see the event name in the timeline only |

### 3.4 Money

| # | Feature | Status | Route / component | Database | Tests | Live DEV | Remaining gaps / dependencies |
|---|---|---|---|---|---|---|---|
| 28 | DHA fee rule: percent of the worker's labour, minimum fee, never more than the labour, zero when labour is zero, materials excluded, snapshot on each quote and fixed once accepted, hidden from customers | BUILT | Settings > DHA fee and dues | `private.dha_fee`, trigger `quotes_dha_fee`, migration 0072 (no customer read) | `dues.test.sql` | Seen: Rs 620 = 20 percent of Rs 3,100 on DW-2806; Dues page says the fee comes out of the quote | The blueprint example (labour 400, 20 percent = 80) matches the formula only while the minimum fee is below 80; the live minimum is Rs 50 |
| 29 | Worker dues list (owing, overdue, payments waiting, suspended, all), per-job dues, payment history | BUILT | `/dues`, `/users/[id]` Dues tab | `admin_dues_list`, `admin_dues_worker`, `admin_dues_counts` | `dues.test.sql`, `dues_payment_detail.test.sql` | Seen: tiles (Outstanding Rs 50, Overdue Rs 0, Payments to check 0, Collected this month Rs 0), one worker row, the account list | Search is by worker name and phone only. No total of waived or rejected amounts on the page |
| 30 | Payment submission and manual verification: amount, method, transaction ID, screenshot; staff approves or rejects with a reason; worker is notified; oldest-due-first allocation | BUILT | `/dues`, worker Dues tab | `admin_dues_payment_decide`, `submit_dues_payment` (worker), `private.dues_rows` | `dues.test.sql`, `dues_payment_detail.test.sql` | No: there are 0 payments waiting on DEV, so the decision screen was not seen today (Peer saw the history table) | NOT VERIFIED live today |
| 31 | Automatic screenshot check (OCR) | PARTIALLY BUILT | check panel in the dues view | `dues_payment_checks`, `dues_check_apply`, cron `dw-dues-check-retry` | `dues_screenshot_check.test.sql`, 53 reader tests | No | The reader service is **not deployed and switched off** (Shariq 26 Nov). Staff approve by hand. It was run on fake screenshots only |
| 32 | Office cash payment | BUILT | worker Dues tab, "Cash at the office" | `admin_dues_record_payment` | `dues.test.sql` | Peer | No receipt number, no "received by" field (the history shows "Checked by"). Owner decision pending |
| 33 | Waive a due (reason 3 to 300 characters, audit row) | PARTIALLY BUILT | worker Dues tab | `admin_dues_waive(p_due, p_reason)` | `dues.test.sql` | Peer | **A waiver is all-or-nothing for one due**: there is no partial amount. No second approver (undecided) |
| 34 | Warn a worker about dues | BUILT | worker Dues tab | `admin_dues_warn` | `dues.test.sql` | No | |
| 35 | Automatic suspension for unpaid dues | MISSING | n/a | nothing writes a suspension from dues; only the reminder cron `dw-dues-reminders` exists | n/a | n/a | By decision (22 Nov) suspension stays manual. The Dues page has a "Suspended" tab for the people staff suspended |
| 36 | Search by payment transaction ID | MISSING | n/a | `admin_dues_list` searches name and phone; the global search does not read payments | n/a | n/a | The transaction ID is visible in the worker's payment history |

### 3.5 Reports, reviews, search

| # | Feature | Status | Route / component | Database | Tests | Live DEV | Remaining gaps / dependencies |
|---|---|---|---|---|---|---|---|
| 37 | Reports list with codes (`RP-0405`), kinds (unsafe, cash and price, no show, poor work, rude or damage, other), tabs Open / Resolved / All, type filter, search | BUILT | `/reports` | `admin_reports_list`, `admin_reports_counts`; enums `report_kind`, `report_status` | `report_tracking.test.sql`, `worker_report.test.sql` | Seen: 5 cases, all resolved, 0 open; tiles "Resolved this week", "Time to first call", "Unsafe cases", "Cash disputes" | Unsafe cases are listed first. There is **no priority field** and no list filter by assignee |
| 38 | Report case page: assigned staff, progress strip, activity timeline, notes, call log, photos, system-generated reports | BUILT | `/reports/[id]` | `admin_report_detail`, `admin_report_add_note`, `admin_report_log_call` | `report_tracking.test.sql` | Peer (a case page); no open case exists today so I did not open one | Assignment is automatic: the first admin who opens it for review or resolves it is recorded. There is **no screen or function to assign or reassign to another admin** |
| 39 | Report decision and outcomes: keep open, warning, suspend, close with no action; a reason is required; the outcome is stored separately from the status | BUILT | `/reports/[id]` | `admin_report_decide`; `reports.action` enum `no_action, warning, suspend` | `report_tracking.test.sql`, `admin_step_up.test.sql` | No | Resolving a report never reactivates anyone. The extra stages in the outside blueprint (assigned, waiting for response, investigation completed, closed) and outcomes (escalated, job-related resolution, resident action) **do not exist** and are not part of this audit's rules |
| 40 | Reviews list: stars (behaviour, completeness, quality) and hire-again, filters 5 / 4 / 3 / low / hidden, worker, category, search, hide or show a review with a reason | BUILT | `/reviews` | `admin_reviews_list`, `admin_set_review_hidden` | `worker_reviews.test.sql`, `admin_operations.test.sql` | No | Stars only: the comment column exists in the table but the portal hides it (`SHOW_REVIEW_TEXT = false`). No rating-trend view. Top Rated rule is editable in Settings |
| 41 | Global search: workers, residents, jobs and reports in one box, by name, phone, CNIC, person code, job code, report code | BUILT | `/search`, sidebar box | the four list functions | `search.test.ts` (portal), `admin_view_audit_and_search.test.sql` | Peer (CNIC search; results show no CNIC) | Does not search payments or applications. Whether typing a full code like `W-2001` finds the person is covered by `person_codes.test.sql`, not seen live |

### 3.6 Settings, admins, audit, communication, analytics

| # | Feature | Status | Route / component | Database | Tests | Live DEV | Remaining gaps / dependencies |
|---|---|---|---|---|---|---|---|
| 42 | Settings: Helpline and windows, Service categories, Areas, Jobs and booking, Workers, DHA fee and dues, Admin accounts, Security, Audit log, System status, Danger zone | BUILT | `/settings` | `admin_settings_get`, `admin_save_settings`, `admin_rules_get`, `admin_rules_save` (14 editable rules in `private.rule_registry`) | `admin_settings_v2.test.sql` | Seen: the section list and the Service categories section (8 of 8 active, add, edit or delete) | Each rule shows meaning, default, range and last editor (per peer). **No reason box on a rule change** (the audit log keeps old and new values) |
| 43 | Admin invitations, remove an admin (reason required; cannot remove yourself or the last admin), sign out other admins, last sign-in | BUILT | Settings > Admin accounts, `/accept-invite` | `invite_staff`, `revoke_staff_invite`, `accept_staff_invite`, `admin_remove_staff`, `admin_signout_other_admins`, `admin_staff_list` | `admin_second_factor.test.sql`, `admin_hardening.test.sql` | No (page not opened today) | Invite link is shown once on screen, not emailed (owner decision pending) |
| 44 | One admin role; any admin can do any admin action; session lasts until sign-out; emailed code at sign-in only | BUILT | `lib/auth.ts`, `private.admin_fresh()` | enum `user_role` has only `resident, worker, admin`; `is_admin()` needs a verified session | `admin_second_factor.test.sql`, `admin_step_up.test.sql`, `scripts/admin-session-rule.test.mjs` | Seen: signed in, no expiry prompt | A permission matrix or several staff roles do not exist (owner decision, see FUTURE PROPOSALS) |
| 45 | Audit log: every admin action writes a row (suspend, reactivate, verification decisions, waive, report decisions, document opening, settings with old and new values); the table cannot be updated, deleted or truncated; only admins can read it; filter by admin, action, date | BUILT | Settings > Audit log | `audit_log`, trigger `audit_log_immutable` (no update, delete or truncate), policy `audit_log_admin_read`, `admin_audit_list` | `admin_view_audit_and_search.test.sql`, `admin_settings_v2.test.sql` | Peer (screen). I did not open the audit screen today | No export. No IP or device on each row |
| 46 | Helpline log (calls, callback done) and the worker-request inbox as the support tools | BUILT | `/helpline`, `/requests` | `admin_helpline_list/summary`, `admin_log_call`, `admin_helpline_callback_done` | `admin_operations.test.sql` | No | These are logs and an inbox, **not a ticket or case system** (see row 49) |
| 47 | Staff message to one person (appears in the worker or customer app as a notice) | BUILT | `/users/[id]` | `admin_send_message` | `notifications_privacy.test.sql` | Seen: "Send a message" box on the worker page | |
| 48 | System status (cron job health, database and storage size, push counters, active admins) | BUILT | Settings > System status | `admin_system_status` | `admin_settings_v2.test.sql` | No | Shows when a push was last sent, not whether any phone received it |
| 49 | Support desk: tickets, assignment, escalation, linking a support issue to a job or report | MISSING | n/a | n/a | n/a | n/a | Only the report call log and the worker-requests inbox exist |
| 50 | Notification monitoring (recipient, type, sent time, delivery result, device, failure reason) | MISSING | n/a | `notifications.push_sent_at` (set when Firebase accepts) is the only delivery field; the retry cron `dw-push-retry` reads it; there is no admin read function for it | n/a | n/a | **FCM acceptance does not prove delivery to a phone.** No delivery receipt is stored. The first real overdue pushes (5 Dec) were accepted by FCM; whether they arrived on the Moto or the emulator was not reported |
| 51 | Announcements | MISSING | n/a | n/a | n/a | n/a | Owner decision |
| 52 | Scheduling calendar (day, week, month) | MISSING | n/a | n/a | n/a | n/a | Only the dashboard's next-8-visits list and the Scheduled stage filter exist |
| 53 | CSV exports (workers, jobs, dues, audit log) | MISSING | n/a | n/a | n/a | n/a | No export anywhere in the portal |
| 54 | Analytics and financial reports (trends, per-category tables, fee collection over time) | MISSING | n/a | n/a | n/a | n/a | The dashboard shows counts and tiles. `/reports` shows four small figures |

---

## 4. Worker and resident workflows (as built)

**Worker, from registration to live.** The worker registers in the worker app with a phone code and submits CNIC, police certificate and a photo. The profile is `incomplete`, then `pending` after submission. Staff open the review page and decide: Approve (verified, can see and quote jobs), Ask for changes, Visit HQ, or Reject, with a reason and a checklist; every decision is audited and the worker is notified. A rejected applicant can be reopened (0054). Approval does not make an account permanently safe: the account status (`active` or `suspended`) is separate from the verification status.

**Suspension.** Staff open the person page, expand Suspend account, read the list of the worker's live jobs and the count, write a reason, optionally pick a number of days (1 to 365) and confirm. The person is signed out everywhere and told the reason. Scheduled and in-progress jobs of that worker are marked "worker suspended" for staff attention; nothing is cancelled. Staff then handle each job with Replace the worker, Cancel, or Resume. A timed suspension lifts itself; otherwise staff reactivate with a reason. Reactivation does not touch complaints, dues or the job flags.

**Resident.** Verified with CNIC and a utility bill, then posts jobs. Staff can suspend or reactivate a resident with the same function. No automatic resident suspension exists, which matches the owner's rule that none is introduced without an approved policy.

## 5. Complete job lifecycle (as built)

Statuses in the database: `draft` (hidden from staff), `open`, `interested`, `quoted`, `accepted` (unused), `scheduled`, `in_progress`, `completed`, `cash_collected`, `reviewed`, `disputed`, `cancelled`, `expired`. The portal groups them in eight stages on the dashboard and ten tabs on the Jobs list.

1. **Posted** (`open`, expires after 24 hours by default; the resident gets a reminder at 20 hours; interested or quoting workers get a worker reminder at 20 hours since 0098).
2. **Interest and quotes.** A worker claims or quotes (`interested`, `quoted`); the quote carries labour, materials, other amount, total, a visit time, and the DHA fee snapshot (staff only). The customer accepts one quote; the others become `not_selected`. A busy worker's quote is held until a finish estimate is given (0057). The worker can revise the price (`revise_quote`, a count is stored).
3. **Time changes.** The customer may ask for another time up to `time_request_max_rounds` (default 3); the worker accepts, counters or declines. Staff see the events by name only.
4. **Scheduled.** The agreed start time is the only time shown. Two hours after it the visit is Overdue in both apps; the worker answers with Start job or "I could not come" (a cancellation request), the customer with "Worker did not come" (a report, kind no show). With `visit_auto_close_days` above 0 a job nobody visited closes as expired after that many days, unless a cancellation request or open report exists.
5. **In progress, completed, cash collected, reviewed.** Cash is recorded by the worker (write once). Completing creates the DHA due for the accepted quote's fee. The resident rates with stars only.
6. **Cancellation.** Either person can request it; staff approve or decline with a note; staff can also cancel a job directly with a reason; a paid job cannot be cancelled. A worker of a cancelled job still sees it (0099), without the customer's details, with the staff's reason.
7. **Expiry and closure.** Open jobs expire (24 hours by default); unvisited scheduled jobs close under the optional rule; a closed job cannot be quoted again and cannot be reopened.
8. **Stuck** is a separate flag that staff see on the dashboard and job page (a scheduled job not started, an in-progress job not completed, cash not recorded), controlled by three hour rules.

Overdue, stuck, report open, cancellation pending and fee status are indicators beside the status, not extra statuses. The job page shows stuck and the fee; it does not show an Overdue badge (row 23).

## 6. Report lifecycle and the actual outcomes

- **Created** by a resident or a worker (or automatically by the system, shown as "System, Automatic") with a kind: `unsafe, cash_price, no_show, poor_work, rude_damage, other`. A code `RP-xxxx` is assigned. Unsafe and cash-and-price reports flag the job for staff.
- **Status** is only `new`, `in_review`, `resolved`. "Keep open" moves a case to `in_review` and assigns it to the admin who acted if nobody was assigned. There is no explicit assign, reassign, "waiting for response" or "closed" status.
- **Evidence tools** on the case page: notes, a call log (who was called, outcome), photos, the linked job, the timeline.
- **Outcome** is stored separately in `action`: `no_action`, `warning` (the person gets a notice with the reason), or `suspend` (the reported person's account is suspended through the same function, which flags live jobs). A reason of 3 to 500 characters is required. Resolving a case does not reactivate a suspended account.
- **On DEV today:** five cases, all resolved, none open. An open case page was not seen live today.

## 7. DHA fee and payment lifecycle

1. The fee is computed once per quote from the labour price (percent, minimum, capped at labour, zero if labour is zero) and fixed when the quote is accepted. The customer never reads it (migration 0072).
2. When the worker records the cash, the fee becomes a due with a due date (`dues_due_days`).
3. The worker pays by JazzCash, Easypaisa, bank or others and submits the amount, method, transaction ID and a required screenshot. Staff approve or reject with a reason; the worker is notified. Payments are applied to the oldest dues first; extra becomes credit.
4. Staff can also record office cash, waive a whole due with a reason, or warn the worker. A reminder runs daily. **No automatic suspension.**
5. States as the portal shows them for one due: To pay, Overdue, Paid, Waived (job page, 0102). A payment is pending, confirmed or rejected.
6. The screenshot reader (OCR) is off. Even when on, the design is that it only helps the reviewer.

---

## 8. Missing functionality (confirmed)

Scheduling calendar. Notification monitoring and delivery receipts. Announcements. Support desk (tickets). CSV or any other export. Trend charts and analytics. Search by payment transaction ID. Overdue badge on the job page and jobs list. Partial waivers. Explicit report assignment and reassignment, and an assignee filter. A priority field on reports. Total-population cards on the dashboard. Jobs, Reports and Activity tabs on the person page. Filters for pending dues, active jobs, category or registration date on the worker list, and for repeated cancellations on residents. A date range, worker, resident or payment filter on the Jobs list. A reason box on settings changes. A receipt number for office cash. A second waiver approver. Staff roles beyond one admin. Automatic suspension for unpaid dues.

## 9. Partially implemented functionality

Dashboard date filters (database yes, live page no). Flagging of live jobs on suspension (only scheduled and in-progress jobs with an accepted quote; flags stay after reactivation). Time-request history (event names only). Overdue visibility (dashboard only). Resident list columns and filters. Waivers (whole due only). Screenshot check (built, deployed nowhere, off).

## 10. Unverified functionality

These are supported by code and tests but were **not seen on the live portal** in this audit, so they are not claimed as live-proven:

- Payment decision screen (0 payments waiting on DEV).
- An open report case page and report assignment (0 open cases on DEV).
- The cancellation queue page (only its counter and the dashboard item were seen).
- An expired job's closure information on the job page.
- A resident's person page and the resident list.
- A job with several quotes, and paid, waived and overdue due states on the job page.
- Reactivation, suspension submit, verification decisions (these change data; deliberately not pressed).
- The Reviews page, the Audit log screen, the Helpline log, Admin accounts.
- Time-change events in the timeline.
- Whether typing a full person code in the search finds the person (covered by a pgTAP test).
- Whether any push reached a phone.

## 11. Owner decisions required

1. **Deploy the dashboard date filters. DONE (6 Dec): pushed to the standalone portal `main` as `11099a8` (Vercel deploys it).** Live look at the new pills and the custom range is still to do.
2. **Short IDs.** The owner decided on 1 Dec and the codes `W-2001` / `R-2001` exist on DEV. `OPEN-QUESTIONS.md` item 34 was corrected on 5 Dec (documentation only; see the list at the end of this file). Showing the code in the worker app and customer app is a separate step (customer app needs a PR to Shariq).
3. **Reactivation and flagged jobs. AGREED DIRECTION; BUILT AND LIVE (migration 0104, applied on DEV 5 Dec).** Reactivating a worker, by hand and by the automatic end of a timed suspension, should clear the `worker_suspended` flags only. `report_*` flags stay untouched. A job with an open report also keeps its flag, and cancelled or closed jobs are never resumed. It was applied on DEV on the owner's instruction.
4. **Overdue on the job page. APPROVED IN PRINCIPLE; BUILT AND LIVE (migration 0105 applied on DEV; the portal is deployed and was checked on DW-2806).** An Overdue badge using the existing two-hour rule (read-only, no rule change). Whether the jobs list gets it too was not part of the approval.
5. **Time-change history on the job page. APPROVED IN PRINCIPLE; BUILT AND LIVE (migration 0105 applied on DEV; the portal is deployed and was checked on DW-2806).** Show the times asked for, proposed and answered, the response and the final agreed time.
6. **Partial waivers**, a second approver for waivers, and a receipt number for office cash (all undecided).
7. **Quote revisions. UNDECIDED, pending Shariq.** The worker app can revise a price today (`revise_quote`). The outside blueprint says revisions are not in the MVP. `revise_quote` stays as it is until Shariq answers; it is not removed or disabled.
8. **Report stages.** If staff want "waiting for response", an assignee filter or a priority, that is a database change that also touches the worker app and Shariq's customer app (they read report status). Needs Shariq.
9. **Reason box on settings changes** (proposed, not decided).
10. **Notification monitoring, announcements, scheduling calendar, analytics scope, support desk, staff roles** (all in FUTURE PROPOSALS; none is decided).
11. **Phone test of the first overdue push** (owner action): did the three pushes for DW-2806, DW-2856 and DW-2805 arrive? **Still unanswered.**

**Documentation corrections made on 5 Dec 2026 after the owner's approval (documentation only, uncommitted):** `docs/OPEN-QUESTIONS.md` item 34, `docs/DECISIONS.md` (dated updates on the 1 Dec entries), `docs/HANDOVER.md`, `docs/ADMIN-PORTAL.md`, `docs/ADMIN-PORTAL-AUDIT-CHECKLIST.md` (a Corrections block and seven inline cells) and this file. No implementation was started.

**Update, 5 Dec 2026, after implementation:** the matrix above describes the portal as audited. Rows 12 (flags kept after reactivation), 14 (reactivation), 22 (time-change history) and 23 (overdue visibility on the job page) have since been addressed by migrations 0104 and 0105 and are applied on DEV and deployed (6 Dec); the matrix describes the portal before that. See docs/ADMIN-PORTAL.md (last section).

## 12. Recommended implementation order

Smallest and safest first; each step is read-only for staff unless noted.

1. Deploy what is already built: push the date filters to the standalone portal (decision 1).
2. Job page, no rule change: Overdue badge, closure reason for expired and closed jobs, time-change details (decisions 4 and 5).
3. Person page: add Jobs and Reports lists and a suspension history list (read-only).
4. Jobs list filters: date range, worker, resident, report open.
5. Search by transaction ID (new read function, staff only).
6. Reactivation clearing flags, if the owner agrees (decision 3).
7. CSV export of the audit log and the dues list (staff only, never include the DHA fee in anything a customer can reach).
8. Then the items in FUTURE PROPOSALS, one at a time, each after its owner decision.

---

## FUTURE PROPOSALS (not built, not decided; none of this exists today)

These are ideas from the outside blueprint and earlier reviews. They must not be described to anyone as existing functionality.

- **Scheduling calendar.** Read-only day, week and month view of scheduled jobs, overdue visits and jobs of suspended workers. No GPS or live location. Needs only existing job data.
- **Notification monitoring.** An admin view of notifications by recipient, type and job. Real delivery status would need delivery receipts from Firebase and Apple, which the system does not collect; with today's data it could only show "created" and "accepted by Firebase". Owner decision.
- **Announcements.** Staff write a message to a group of workers or residents. Needs an audience rule, a limit on who may broadcast and preview before sending. Owner decision.
- **Support desk.** Tickets with an owner, status, link to a job or report, and escalation. Today there is the helpline log, the worker-requests inbox and the report call log.
- **Advanced analytics.** Trends, per-category tables, fee collection over time, resolution times, rating trends. Scope undecided.
- **Expanded staff roles.** Several roles and a permission matrix. The owner decided on 19 Nov that there is one admin role; any change needs Shariq.

---

## 13. Corrections to my own earlier statements in this conversation

In the quick review I gave you before this audit I said some things the code does not support. Corrected here:

- I said short readable person IDs did not exist. **They do** (`W-2001`, `R-2001`, migration 0089, on DEV). What does not exist is the outside blueprint's `DW-W-0001` format.
- I said I found no way to suspend or reactivate a resident. **There is one**: `admin_set_account_status` accepts residents and workers. It is manual only.
- I said transaction ID is searchable in the dues search. **It is not**: that search matches worker name and phone only.
- I said time requests and expiry had no evidence in the portal. The events are recorded and appear in the job timeline by name; the details are missing, not the events.

## 14. Verification performed and limits

- **Done:** repository search and reading as listed in section 2; `supabase migration list --linked` (read-only, shows all migrations through 0103 on DEV); live read of the pages listed in section 2. No write, no button press, no form submit.
- **Not done:** no test suite was run; the customer app was not opened; the Vercel settings were not read; no phone was used.
- **Uncertainty:** "Peer" rows rest on the other session's notes from earlier today. The live portal and the database can change while this is read; for example a job was cancelled by staff six minutes before I opened the dashboard (not by me).
