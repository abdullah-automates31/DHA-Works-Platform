# Admin portal: blueprint audit checklist (5 Dec 2026)

> **A record of 5 Dec 2026, not today's state (note of 23 Dec 2026).** The sign-in rule changed on 6 Dec: a staff sign-in lasts 2 days, then a new emailed code (still no idle logout). Analytics, date filters, the job page's money card and the HQ visits are built. Today: [PROJECT-OVERVIEW.md](PROJECT-OVERVIEW.md) section 5.

Source: the "Complete Admin Portal Blueprint" the owner pasted on 5 Dec 2026 (written by the Claude co-work chat).
Method: read-only. I compared the blueprint with the routes in `apps/admin/src/app/(portal)`, the features folders, the `admin_*` database functions, `docs/ADMIN-PORTAL.md` and `docs/DECISIONS.md`.
**Verified on 5 Dec 2026 in the owner's signed-in Chrome on the live DEV portal (read only: pages opened and read, no button pressed, nothing saved).** Rows marked "Verified" were seen on screen; the rest rest on the code and docs. The data is fake test data.

Legend: **Done** = built. **Partial** = built in part (what is missing is listed). **Missing** = not built. **Verify** = needs a look in the live portal. **Conflict** = the blueprint contradicts an owner rule or decision; do not build as written.

## Conflicts with owner rules (read first)

| Blueprint says | Owner rule / decision | What to do |
|---|---|---|
| 15E and 18: session timeout, 30-minute idle logout, "15-minute step-up" | HARD RULE (14 Nov, 18 Nov, 5 Dec): an admin sign-in lasts until sign-out; no expiry, no max age, no idle logout. Step-up code was switched off by 0060 (18 Nov). | Do not build any of these. Remove them from the plan. The blueprint's "keep" list is out of date. |
| 14: seven staff roles and a permission matrix | 19 Nov owner decision: staff roles not built, one admin role. Matrix "to be finalised with Shariq". | Needs an owner decision before any work. |
| 9E and 18: second approver for large waivers | Not decided. (Owner refused a second approver only for admin password reset.) | Owner decision. |
| 11: reported reviews, written comments | Reviews are star-based; the text column is hidden on purpose (`SHOW_REVIEW_TEXT = false`). | Keep stars only. Review moderation exists (hide/show a review). |
| 9: customer must never see the DHA fee | Migration 0072. | Any new screen or export must keep it staff and worker only. |
| 7: no GPS | Out of scope for the MVP. | Keep out. |

## Corrections and decision status after the capability audit (5 Dec 2026, later)

Source: `docs/ADMIN-PORTAL-CAPABILITY-AUDIT.md` (read-only audit: code inspection plus live reads of the portal). Documentation only; no code, migration, test or database was changed for these corrections. Rows below that this block contradicts were written earlier the same day and are fixed inline where the cell was clearly stale.

**Verified facts that correct or refine this checklist**

- **Readable person codes exist:** workers `W-2001...`, residents `R-2001...` (migration 0089, decided 1 Dec, applied on DEV). The formats `DW-W-0001` / `DW-R-0001` from the outside blueprint do not exist and were never decided.
- **Residents can be suspended and reactivated by staff**, with the same function as workers (`admin_set_account_status`). It is manual only; no automatic resident suspension exists.
- **Dues search** matches the worker's name and phone only. Searching by payment transaction ID is not possible anywhere (the ID is visible in the worker's payment history).
- **Time-change events** (`time_change_requested / accepted / countered / declined`) are recorded and appear in the job's Full timeline by name, with date and actor. The timeline does **not** show the times asked for, proposed or answered, or the reason.
- **Suspending a worker flags only** jobs in `scheduled` or `in_progress` that have that worker's accepted quote (`under_review_reason = 'worker_suspended'`). Quoted or interested jobs are not flagged. Nothing is cancelled.
- **Reactivating a worker does not clear those flags.** Staff clear each job individually with Resume (a note is required). A timed suspension that ends by itself behaves the same way.
- **The job page has no Overdue badge.** The dashboard shows overdue visits; the job page shows only the "looks stuck" notice. Overdue (computed, two hours after the agreed time) and Stuck (a stored flag) are different things.
- **Waivers are all-or-nothing per due**: the reason is required, there is no partial amount.
- **Automatic suspension for unpaid dues is not implemented.** Only a daily reminder runs; suspension stays manual (decision of 22 Nov).
- **Quote revisions exist in the worker app** (`revise_quote`, `quotes.price_revisions`, event `quote_revised`). Whether they belong in the MVP is **undecided and needs Shariq**. `revise_quote` is not removed or disabled.
- **The pre-suspend list of live jobs and the DHA fee with all quotes on the job page are built** (migration 0102, on DEV, live on the portal); items 1 and 3 of "Verified findings" below and the Suspend and job-page rows were true when written and are now fixed.
- **Dashboard date filters:** migration 0103 is applied on DEV and the portal change is pushed to the standalone portal `main` (`11099a8`, deployed on Vercel, 6 Dec). Pills: Today, Yesterday, 7, 30, 90 days, This month, Last month and a Custom date form. Not yet looked at in a browser by me: the pills, a custom range, an empty range and the Suspend "and N more" fold.

**Decision status (nothing here is implemented)**

| Item | Status |
|---|---|
| Reactivation clears `worker_suspended` flags, for the manual button and for the automatic end of a timed suspension | **Agreed direction. BUILT AND LIVE (migration 0104, applied on DEV).** `report_*` flags stay untouched; a job with an open report also keeps its flag. Applied on DEV on the owner's instruction |
| Overdue badge on the job page (the existing two-hour rule) and time-change details (requested, proposed, answered, final time) | **Approved in principle. BUILT AND LIVE (migration 0105 applied on DEV; portal deployed)** |
| Quote revisions in the MVP | **Undecided, pending Shariq** |
| Dashboard date filters on the live portal | Built in the database and the monorepo; **not deployed** |
| Partial waivers, second waiver approver, receipt numbers, report stages, announcements, notification monitoring, analytics scope, staff roles | Undecided (see the owner-decision list at the end of this file) |

**Live-verification gaps (not seen on the live portal, so not claimed as verified):** the payment-decision screen (no pending payment on DEV), an open report case (all five DEV reports were resolved), the cancellation queue page, an expired job's closure details, a resident's detail page, a job with several quotes, and the paid, waived and overdue fee states on the job page.

## 1. Navigation

| Item | Status | Note |
|---|---|---|
| Overview: Dashboard, Global Search | Done | Sidebar search box opens `/search` |
| Operations: Jobs, Cancellations | Done | `/jobs`, `/jobs/cancellations` |
| Operations: Scheduling, Needs Attention, Expirations as own pages | Missing | Needs attention is a dashboard block; upcoming visits are a dashboard list |
| People: Workers, Residents, Verification | Done | `/workers`, `/residents` (verification queue and review), `/users` (accounts) |
| Finance: Dues, Payment verification | Done | `/dues` holds both. Financial reports page: Missing |
| Quality: Reports, Reviews, Worker requests | Done | `/reports`, `/reviews`, `/requests` |
| Quality: Notifications and announcements | Missing | |
| System: Staff, Settings, Audit log, Security | Partial | All inside `/settings` (Admin accounts, Audit log, Security, System status), not separate pages |

## 2. Dashboard

| Item | Status | Note |
|---|---|---|
| Top cards (workers/residents to review, open reports, jobs) | Done | |
| Cards: total workers/residents, approved, active, open, cancelled, expired, pending dues | Partial | Stage counts and fee tiles exist; "totals" cards do not |
| Needs attention with priority, age, reference, person | Done | Urgent to low, max 15, total in the heading (code; dashboard seen in the 5 Dec speed test) |
| Needs attention: assigned admin, sort options, "Take action" | Missing | Items open their record; no sort control |
| Jobs by stage (clickable) | Done | Eight stages |
| Today's operations, upcoming schedule, overdue, DHA fees | Done | Dashboard v3 (0094) |
| Date filters | Partial | Live portal: Today, 7, 30, 90 days only. Yesterday, this month, previous month and a custom range exist in the database (0103, applied on DEV) but the portal change is not deployed (see Corrections) |
| Trend charts (jobs over time, cancellations, fee collection) | Missing | Numbers only |
| Performance | Done | One RPC (`admin_dashboard`). The browser's 30+ requests are link prefetches, not data (5 Dec measurement; DOM ready about 560 ms) |

## 3. Global search

| Item | Status | Note |
|---|---|---|
| One box, grouped results (workers, residents, jobs, reports) | Done | Five rows per group, "See all" |
| Search by name, phone, job code | Done | |
| CNIC | Done (Verified) | Searching "42101" in the global search finds workers and residents; the results show name, ID, phone, category and phase but no CNIC. The person page shows the CNIC masked (`42101-*******-7`) |
| Payments (transaction ID), applications | Missing | Worker and resident IDs (W-2001, R-2002) are shown in results; whether typing an ID finds it: not tested live (the person-code search is covered by pgTAP `person_codes`). Payment transaction IDs are not searchable anywhere: the dues search matches worker name and phone only |
| Recent searches, suggestions | Missing | |

## 4. Workers

| Item | Status | Note |
|---|---|---|
| List with filters (verification, status) | Done | `/workers` queue, `/users` list |
| Columns | Partial (Verified) | `/users` list shows Worker (name, W-ID, phone), Category, Areas, Rating, Jobs done, Reports, Status. No Dues column, no registered date, no verification column (that is on the `/workers` queue). Filters: All, Active, Suspended, Closed by worker, With open reports, phase, search. Not there: Pending dues, Active jobs |
| Detail tabs: Overview, Reviews, Dues | Done | `/users/[id]` |
| Detail tabs: Verification | Done | `/workers/[id]` review page (Approve, Visit HQ, Ask for changes, Reject, reopen rejected) |
| Detail tabs: Jobs, Reports, Activity | Missing (Verified) | The person page has exactly three tabs: Overview, Reviews, Dues. Overview holds: profile facts, open-report count, past suspensions count, DHA dues summary, **Recent jobs** (with "See all jobs"), Documents (links last 5 minutes, opening is audited), Account (Suspend, Send a message), Staff notes. No list of the reports themselves on the person page, no activity history |
| Suspend with reason and optional days, reactivate | Done (Verified) | Form: reason, days (1 to 365, empty = until reactivated). **No warning about active jobs before suspending**: the page only says "Their live jobs are flagged for staff" (the flag appears afterwards on the dashboard as "suspended but still has"). Needs a pre-suspend check (built later the same day, see Corrections) |
| Internal notes | Done | `admin_add_staff_note` |
| Export workers | Missing | No CSV anywhere in the portal |
| Request replacement documents | Done | Worker requests |

## 5. Residents

| Item | Status | Note |
|---|---|---|
| List, detail, jobs, reports, reviews given | Partial | `/residents` is the verification queue; the person page is shared with workers |
| Restrict or restore account, notes | Done | Suspend and reactivate, notes |
| Filters: repeated cancellations, open reports | Missing | |

## 6. Jobs

| Item | Status | Note |
|---|---|---|
| List with stage and status filters, code search | Done | |
| Separate quote, payment, report and cancellation indicators | Partial (Verified) | List columns: Job, Service, Resident, Worker, Area, Quote, Status, Updated, Flag. The Flag shows "Cancel request"; a "Cancellation requests (2)" tab exists. No payment or report indicator. Filters: ten status tabs, phase, category, "Posted today", search. Not there: date range, worker, resident, visit date, DHA fee status |
| Job page: progress, reports on the job, cancellation request, staff actions | Done | Four sections in `JobView.tsx` |
| Job page: quotes, fee, payments, rescheduling | Partial (Verified; the fee and all quotes were added later the same day, see Corrections. Time-change events show by name only) | Seen on a scheduled and a cash-collected job: Quote breakdown (labour, materials with item names, total, accepted time) for the **accepted quote only**; Cash (agreed versus recorded by worker, flagged if different); Progress stepper; Full timeline (posted, quote sent, accepted, scheduled, started, completed, cash collected, stuck); Reports on this job; Staff actions. A stuck notice shows. **Not on the job page:** other (rejected) quotes, the DHA fee and its calculation, the job's due and payments (they are on the worker's Dues tab), rescheduling or time-request history, expiry or closure reason for expired jobs (not checked on an expired job) |
| Close job, replace worker, resume, cancel by staff | Done | `admin_cancel_job`, `admin_job_replace_worker`, `admin_job_resume` |
| Reopen job | Do not build | Not in the lifecycle rules (a closed job cannot be re-quoted) |
| Arbitrary status change | Do not build | Blueprint agrees |

## 7. Scheduling

| Item | Status | Note |
|---|---|---|
| Day, week, month calendar and list | Missing | Dashboard shows the next 8 visits; the Jobs list can filter by stage |

## 8. Cancellations, expirations, overdue

| Item | Status | Note |
|---|---|---|
| Cancellation queue, approve or reject with reason, previous decisions | Done | `/jobs/cancellations` |
| Overdue visits | Partial | In Needs attention and today's counts (rule: 2 hours after the agreed time); no own queue, no auto-closure eligibility view. On the Jobs list a scheduled job past its time shows only as "Scheduled" with a stuck notice on its page |
| Expired jobs queue with expiry type and reason | Missing | Visible only through the Expired stage filter |

## 9. DHA fees and dues

| Item | Status | Note |
|---|---|---|
| Overview tiles, dues list, filters | Done (Verified) | `/dues`: tiles Outstanding, Overdue, Payments to check, Collected this month; tabs Owing, Overdue, Payments waiting, Suspended, All; one row per worker (Owes, Overdue, Next due, Waiting, Paid so far, Account). Per-job dues (fee, paid, left, added, due, status, Waive with reason) and the payment history (when, amount, how, transaction ID, status, checked by) are on the worker's Dues tab. No total of waived or rejected on the page |
| Payment verification with screenshot, reasons, typed-versus-screenshot numbers | Done | Screenshot reader itself is OFF (Shariq, 26 Nov); staff approve by hand |
| Approve, reject with reason, worker is notified | Done | `admin_dues_payment_decide` |
| Office cash payment | Done (Verified) | Worker's Dues tab: "Cash at the office" with amount, method, reference and note; "Record payment". No generated receipt and no receiving-staff field (the history table shows "Checked by") |
| Waive with reason | Done | `admin_dues_waive`; waives a whole due only (no partial amount); second approver: Missing (owner decision) |
| Allocation across several dues, no double counting | Done | Oldest-first ledger, `my_payment_detail` on the worker side; covered by pgTAP |
| Warn a worker | Done | `admin_dues_warn` |
| Financial reports and CSV | Missing | |

## 10. Reports and complaints

| Item | Status | Note |
|---|---|---|
| List with tabs, detail page, decisions (no action, warning, suspend) | Done | `/reports`, `/reports/[id]` |
| Notes, call log, assignment | Done (Verified) | Case page shows "assigned to <admin>", a case-progress strip, activity timeline, outcome, notes and "Log a call". List columns: Type, Case, Reported by, Against, Job, Status, Opened; tabs Open, Resolved, All plus type filters; search. No list filter by assignee |
| Statuses "Awaiting information", "Dismissed", escalate | Missing | Outcomes are no action, warning, suspend |

## 11. Reviews

| Item | Status | Note |
|---|---|---|
| List, star filter, hide or show a review | Done | `admin_reviews_list`, `admin_set_review_hidden` |
| Rating trends, hire-again statistics | Missing | |

## 12 and 13. Support, notifications

| Item | Status | Note |
|---|---|---|
| Support inbox | Done | Worker requests (messages, documents, name and phone changes, account closures) |
| Staff message to one person | Done | `admin_send_message` |
| Announcements to all workers or residents, drafts, scheduling | Missing | Not requested before; needs an owner decision and a limit on who may broadcast |
| Notification delivery monitoring | Missing | System status shows the functions' health only |

## 14 to 18. Staff, settings, analytics, audit, security

| Item | Status | Note |
|---|---|---|
| Invite and remove admins, last sign-in | Done | Settings, Admin accounts |
| Roles and permissions | Conflict | See the top table |
| Settings: DHA fee, job rules (9 rules), categories, areas, helpline | Done | Each rule shows its meaning, default, range and who last changed it. **No reason box on rule changes** (a reason is required only when removing an admin); old and new values are in the audit log |
| Audit log: filter by admin, action, dates; changed values | Done | Read only. Missing: IP or device on each row, export. (Admin accounts show last sign-in; the database function also returns the last IP and last active time) |
| Sign out every other admin session | Done | |
| List active sessions, revoke one, failed sign-in attempts | Missing | Per-admin last sign-in exists; no session list, no revoke of one session, no failed-attempt screen. Limits exist in the database |
| Analytics and business reports | Missing | Only dashboard numbers |
| CSV export on any list | Missing | |

## Verified findings that change the plan (5 Dec 2026, live DEV portal)

1. **(Fixed later on 5 Dec by migration 0102.) The job page did not show the DHA fee** or the job's due, and shows only the accepted quote. That is the biggest gap for "worker disputes the fee": staff must open the worker's Dues tab and find the job there.
2. **The person page has three tabs only** (Overview, Reviews, Dues); there is no Jobs, Reports or Activity tab. The Overview does include recent jobs and a link to all jobs.
3. **(Fixed later on 5 Dec by migration 0102: the Suspend box lists the live jobs.) Suspending did not warn about active jobs.** The jobs are flagged afterwards, and only scheduled and in-progress jobs with that worker's accepted quote.
4. **CNIC search already works in global search and the results do not print it.** The earlier "Partial" was wrong.
5. **Reports already have assignment**, a progress strip and a timeline. Nothing to build there except an assignee filter if wanted.
6. **The Jobs list cannot filter by date, worker or resident**, and cannot show payment or report indicators.
7. **Rule changes in Settings carry no reason box.**

## Recommended implementation order (items 1 to 3 BUILT 5 Dec; the rest not started)

Small, read-only or low-risk first; none conflicts with an owner rule.

1. **(BUILT and LIVE 5 Dec (committed, applied on DEV): migration 0102 `admin_job_money`; job page cards "DHA fee and dues" and "All quotes"; pgTAP `admin_job_money` green on TEST, proved able to fail.)** **Job page: DHA fee, due and payment status, and every quote.** Read-only; reuses the dues data; staff and worker only, never customer-visible. Answers "worker disputes the fee" in one screen.
2. **(BUILT 5 Dec, same state: `admin_worker_live_jobs`, list inside the Suspend box.)** **Pre-suspend check:** show the worker's live jobs (count and codes) in the Suspend box before the button; no change to the suspend rule.
3. **(BUILT 5 Dec: migration 0103 `admin_dashboard` accepts yesterday, this_month, prev_month and `custom:YYYY-MM-DD:YYYY-MM-DD`; applied on DEV after pgTAP `admin_dashboard_ranges` passed on TEST and was proved able to fail with four sabotages; portal pills Yesterday, This month, Last month, Custom with a date form; portal deployed 6 Dec.)** **Dashboard date filters** (Yesterday, this month, previous month, custom).
4. **Jobs list filters:** date range, worker, resident, plus a report and a payment indicator.
5. **Person page tabs:** Jobs and Reports (data exists in `admin_user_detail` and the lists).
6. **CSV export** for Workers, Jobs, Dues and the audit log (staff only; no CNIC).
7. **Own queues** for Overdue and Expired jobs, then a read-only scheduling calendar.
8. **Global search** for payments (transaction ID) and applicants.
9. **Reason box on Settings changes** (needs the owner's yes: it changes the audit trail wording).

Needs an owner decision first: staff roles, second approver for waivers, announcements, notification monitoring, analytics scope, receipt numbers for office cash.

Left out on purpose: session timeout, idle logout, step-up, GPS, written reviews, arbitrary status changes, reopening a closed job.
