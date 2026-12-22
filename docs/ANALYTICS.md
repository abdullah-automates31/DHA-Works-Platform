# Analytics and business reports (admin portal)

Status: **Built 9 Dec 2026** (all phases, owner: "all phases and create the analytics page"). Migrations **0111**
(`20261209100000_admin_analytics.sql`) and **0112** (`20261209110000_dashboard_completed_from_jobs.sql`) and **0114**
(`20261209140000_analytics_export_no_free_text.sql`, found in the live check: the dues export still carried the free-text
`waive_reason`; exports now also return their column order) are applied on TEST and DEV. **0116**
(`20261211100000_analytics_speed.sql`, 11 Dec: monthly report 3.4 s to 0.4 s, event index) is applied on TEST and DEV
(owner approved it for DEV on 12 Dec; commit `d17eae3`; section 10a). pgTAP `supabase/tests/admin_analytics.test.sql` (proved able to fail with three wrong versions: UTC buckets, last approval
instead of first, plain average instead of the weighted score); portal `/analytics` (seven sections, CSV exports) and
`/analytics/monthly` (printable). Checked live on 9 Dec in Chrome against DEV: all 7 sections x 10 periods load, the
figures match independent SQL counts (jobs, completed, fees, rating), Dashboard and Analytics agree on completed jobs, and
all six exports download with a BOM, no forbidden column and no formula cell. The owner accepted every proposal of section 12 on 9 Dec. When a number in the portal disagrees
with this file, the portal is wrong. Owner decisions are marked **(owner)**; **(proposal)** marks what the owner accepted on 9 Dec.

Approval rules for this feature (owner, 8 Dec 2026): all work stays on DEV and TEST first. No production migration, no
production data change and no production deploy without the owner's explicit approval. Writing migrations starts only
when Phase 1 begins (next free number when this was written: 0111; check `supabase/migrations` first, other sessions take
numbers too).

---

## 1. Ground rules (apply to every metric)

1. **Staff only, read only.** Each function is `public.admin_analytics_*`, `security definer`, `set search_path = ''`,
   `stable`, and refuses with `42501` unless `public.is_admin()` (a verified session less than 2 days old, migration
   0110). No grant to `anon`. Helpers live in `private` and have every grant revoked. No analytics function writes,
   except the export audit and rate-limit row (section 9).
2. **Karachi time throughout (owner).** Every bucket, day, week and month is a calendar period in `Asia/Karachi`
   (UTC+5, no daylight saving). Windows are half open, `[from, to)`. A row stamped 18:59:59 UTC belongs to that Karachi
   day; a row stamped 19:00:00 UTC belongs to the next one.
3. **Ranges and buckets (owner).** The bucket follows the length of the period: by day up to 31 days, by week up to 190 days
   (6 months; weeks start on Monday, Karachi), by month beyond that. Periods: `today`, `yesterday`, `7d`, `30d`, `90d`, `this_month`,
   `prev_month`, `6m`, `12m`, `24m` and `custom:YYYY-MM-DD:YYYY-MM-DD` (whole Karachi days, both ends included, from 2020-01-01, at
   most 731 days, i.e. 24 months); anything else is refused (`22023`). Exports also accept `all` (from 2020). Every series returns
   **every** bucket in the window, with zeros, so a chart never skips a quiet day.
4. **Always compare with the previous period (owner).** Shown as the absolute change and the percent change. When the
   previous value is 0 the percent is shown as "new", never as infinity. Exactly what each period covers (as built in
   `private.analytics_window`, 0111; "today" is the Karachi day; every window ends at the end of today unless stated):

   | Period | Window | Compared with | Bucket |
   |---|---|---|---|
   | `today`, `yesterday` | that Karachi day | the day before | day |
   | `7d`, `30d`, `90d` | the last 7, 30 or 90 days, today included | the same number of days just before | day, day, week |
   | `this_month` | the 1st of this month to today | **the same days of last month** (1 to 9 Dec against 1 to 9 Nov), never past its end | day |
   | `prev_month` | all of last month | the whole month before it | day |
   | `6m` | the Monday 25 weeks before this week's Monday, to today (26 whole weeks) | the same number of days just before | week |
   | `12m`, `24m` | the 1st of the month 11 or 23 months ago, to today | the same number of days just before | month |
   | `custom:A:B` | A to B, both included | the same number of days just before | by length (rule 3) |
   | `all` (exports only) | 2020-01-01 to today | – | – |

   The monthly report (`admin_analytics_monthly`) always compares a whole month with the whole month before; a month
   that is not over yet is marked "not over yet".
5. **One helper decides the window:** `private.analytics_window(p_range text, p_now timestamptz)` returns the window, the
   previous window, the bucket and the first and last day. The public functions pass `now()`; the tests pass a fixed `p_now`, so
   rolling ranges are tested without waiting for the clock.
6. **The date that decides the period is always the date of the thing being counted** (table in section 3), never
   `updated_at` and never the date of a later status change.
7. **History is not rewritten by current status (owner).** An approval is counted on the day staff approved, even if the
   worker is now suspended or was later rejected after a reopen. A fee is counted as accrued on its accrual day even if
   it was waived later (the waiver is its own number, on its own day).
8. **Separate numbers stay separate (owner).** Accrued, collected, waived and outstanding DHA fees are never added
   together or shown as one figure. Cancelled, expired, closed without a visit, and late visits or no-shows are never
   combined into one rate.
9. **Medians and the 90th percentile** use `percentile_cont(0.5)` and `percentile_cont(0.9)` over seconds and are shown
   in minutes, hours or days. The average is shown next to them where the owner asked for it (staff response times).
   With fewer than 5 values the function returns `null` and the portal shows "Too few to measure". The count `n` is
   always returned.
10. **Money is whole rupees** (the columns are integers). Sums are `bigint` in SQL and are never rounded twice.
11. **Development data label (owner). REMOVED 13 Dec 2026 (owner: "remove this"): no banner on any page or print.** DEV holds seeded and test jobs. When the portal's Supabase URL is the DEV project
    (ref `xiozwoocisesgmegewww`), every analytics page and the printed monthly report carry the banner "Development data:
    test jobs and fake people, not business results". The check lives in the portal (one function, unit-tested), not in
    the database, so the same migration can ship to production unchanged. Nothing on DEV is cleaned or re-seeded for
    analytics (owner: "do nothing").

---

## 2. What the event history can and cannot carry (verified 8 Dec 2026)

Read-only checks on DEV (counts only, no personal data):

| Source | Result on DEV |
|---|---|
| `jobs.posted_at`, `started_at`, `completed_at` | Complete: 0 jobs missing the date for the stage they reached |
| `job_events` `posted` | Missing for 71 jobs |
| `job_events` `quote_accepted` | Missing for 27 jobs that have an accepted quote |
| `job_events` `started` / `completed` / `cash_collected` | Missing for 5 paid jobs |
| Cancellation date (`job_events` `cancelled` or `cancelled_by_staff`) | 20 of 20 cancelled jobs have it |
| Expiry date (`job_events` `expired` or `closed_no_visit`) | 56 of 56 expired jobs have it |
| `quotes.decided_at` for accepted quotes | 62 of 62 |
| Approval date (`verification_decisions`, decision `approve`) | 8 of 10 approved accounts; 2 seeded accounts have no decision row |
| Submission date (`audit_log` `submit_for_review`) | 10 of 10 accounts that have a decision |
| Report decision (`audit_log` `report_resolved`, actor = staff) | 5 of 5 resolved reports |
| Payment and cancellation-request decisions (`decided_at`, `decided_by`) | 7 of 7 each |

Cause of the gaps: the scripts in `supabase/dev/` (`hosted_dev_fake_my_jobs`, `hosted_dev_fake_open_jobs`,
`hosted_dev_fake_resident_jobs`, `hosted_dev_fake_time_jobs`, `seed_local_operations`, `seed_open_jobs`,
`seed_worker_journey`) insert jobs straight into the table and write no `job_events`. Jobs made through the apps always
have their events (`private.record` writes the event and the audit row in one transaction).

**Rule that follows:** analytics reads the dated columns of the source tables (section 3). It reads `job_events` only
for the two dates that have no column (cancellation and expiry/close-without-visit), and those two were complete on DEV.
The two seeded accounts with no approval record are never counted as "approved" in any period; they still count in
"approved now" (a point-in-time number).

**Dashboard mismatch to fix in Phase 1 (proposal):** the dashboard's "Jobs completed" (period) and "Completed today"
count `job_events` `completed`, so on DEV they undercount the 5 seeded jobs. Analytics counts `jobs.completed_at`. I
propose switching the two dashboard numbers to `completed_at` in Phase 1 so the dashboard and analytics never disagree,
with a pgTAP check that both give the same answer.

---

## 3. Which date counts for what

| Thing counted | Table | Date that decides the period | Who did it (for staff workload) |
|---|---|---|---|
| Job posted | `jobs` (status not `draft`) | `posted_at` | - |
| First quote received | `quotes` | `min(created_at)` per job | - |
| Job booked (quote accepted) | `jobs.accepted_quote_id` -> `quotes` | `quotes.decided_at` | - |
| Job started | `jobs` | `started_at` | - |
| Job completed | `jobs` | `completed_at` | - |
| Cash recorded by the worker | `cash_records` | `worker_recorded_at` | - |
| Job cancelled | `job_events` `cancelled` (resident) or `cancelled_by_staff` | event `created_at` | event actor |
| Expired without a booking | `jobs.status = 'expired'` with an `expired` event | event `created_at` | - |
| Closed without a visit (auto-close, 0088) | `job_events` `closed_no_visit` | event `created_at` | - |
| Review | `reviews` (`hidden_at is null`) | `created_at` | - |
| Report filed | `reports` | `created_at` | - |
| Report resolved | `reports` | `resolved_at` | `audit_log` `report_resolved` actor |
| Cancellation request decided | `cancellation_requests` | `decided_at` | `decided_by` |
| Application submitted | `audit_log` `submit_for_review` | `created_at` | - |
| Verification decision | `verification_decisions` | `decided_at` | `decided_by` |
| DHA fee accrued | `worker_dues` | `accrued_at` | - |
| DHA fee waived | `worker_dues` (`waived_at` not null) | `waived_at` | `waived_by` |
| Dues payment confirmed / rejected | `dues_payments` | `decided_at` | `decided_by` |
| Office cash recorded by staff | `dues_payments` (`method = 'office_cash'`) | `created_at` | `created_by` |
| Account suspended / reactivated | `audit_log` `account_suspended` / `account_reactivated` | `created_at` | actor |
| Worker or resident registered | `profiles` (role `worker` / `resident`) | `created_at` | - |
| Helpline call logged | `helpline_calls` | `called_at` | `logged_by` |

Worker cash (`cash_records` amounts) is never used as a money figure (same rule as the dashboard fee card); only its date
is used, to count paid jobs.

---

## 4. Overview and Jobs (Phase 1)

### 4.1 Headline counts (dated, section 3)

| Metric | Definition |
|---|---|
| Jobs posted | `jobs` with `status <> 'draft'` and `posted_at` in the window |
| Jobs booked | jobs whose accepted quote has `decided_at` in the window |
| Jobs completed | `completed_at` in the window. A job later disputed still counts: the work was marked complete that day |
| Jobs paid | `cash_records.worker_recorded_at` in the window |
| Jobs cancelled | cancellation events in the window, split into "by the resident" (`cancelled`) and "by staff" (`cancelled_by_staff`) |
| Expired without a booking | `expired` events in the window |
| Closed without a visit | `closed_no_visit` events in the window |

These are **seven separate numbers**. None is derived from another, and none is subtracted from "posted".

### 4.2 Outcome of the jobs posted in the window (cohort, "so far")

For the jobs posted in the window, where each one stands now. Each job falls in exactly one bucket, so the buckets add up
to "Jobs posted":

1. Completed: `completed_at is not null`.
2. Cancelled: status `cancelled`.
3. Closed without a visit: status `expired` and a `closed_no_visit` event exists.
4. Expired without a booking: status `expired` and no `closed_no_visit` event.
5. Disputed before completion: status `disputed` and `completed_at is null`.
6. Still open or in progress: everything else.

- Completion rate (cohort) = bucket 1 / jobs posted.
- Cancellation rate (cohort) = bucket 2 / jobs posted.
- Expiry rate (cohort) = bucket 4 / jobs posted.

Bucket 6 is always shown next to the rates, because a recent window still has open jobs. The page and the printed report
show "as of <time>", since a month's rate can still rise while its last jobs finish. That is maturity, not a rewrite of
history.

### 4.3 Funnel (same cohort)

The steps are posted, got at least one quote, booked (`accepted_quote_id is not null`), started (`started_at`), completed
(`completed_at`), paid (`cash_records.worker_recorded_at`) and reviewed (a visible review exists). Each step counts jobs
that reached it, whatever their status now. A booked job that was later cancelled still counts as booked.

### 4.4 Speed (same cohort)

| Metric | Definition |
|---|---|
| Time to first quote | `min(quotes.created_at) - posted_at`, jobs with at least one quote. A busy worker's held quote counts from its `created_at`. |
| Time to booking | accepted quote `decided_at - posted_at` |
| Visit to completion | `completed_at - started_at` |

Each shows the median, the 90th percentile and n (rule 1.9).

### 4.5 Breakdowns

Every count in 4.1 and 4.2 is also available by category (`jobs.category_id`) and by DHA phase (`jobs.phase`) for the
window. The jobs trend chart has posted, completed and cancelled per bucket, as three separate lines.

---

## 5. Money (Phase 2)

There are two families of numbers, and they never share a total (owner).

### 5.1 Accepted job value: an estimate, never money received

| Metric | Definition |
|---|---|
| Accepted job value | `sum(quotes.total)` over `jobs.accepted_quote_id`, dated by `quotes.decided_at`. Labour, materials and other amounts are included. A replaced worker's old quote is not counted, because the job no longer points to it. |
| ... of which later cancelled | the same sum for those jobs that now have status `cancelled`, shown under it |
| Completed job value | `sum(quotes.total)` for jobs with `completed_at` in the window |
| Average booked job | accepted job value / jobs booked |

Always labelled **"Estimated job value (from accepted quotes, not money paid)"**. Nothing here reads `cash_records`.

### 5.2 DHA fee: the verified platform money

| Metric | Definition | Kind |
|---|---|---|
| Fees accrued | `sum(worker_dues.amount)` by `accrued_at`, including dues later waived | period |
| Fees waived | `sum(worker_dues.amount)` by `waived_at` | period |
| Fees collected | `sum(dues_payments.amount)`, `status = 'confirmed'`, by `decided_at`, split by `method` (office cash separate) | period |
| Payments rejected | count and sum, `status = 'rejected'`, by `decided_at` (not money) | period |
| Outstanding now | `private.dues_workers(null)`: owed minus awaiting, the same rule as the dashboard card | now only |
| Awaiting confirmation now | pending payments up to what is owed | now only |
| Worker credit now | overpayments held as credit | now only |

A payment sent on 31 March at 23:00 (Karachi) and confirmed on 1 April counts as collected in **April** (the
confirmation date). Collected can be more than accrued in a month: that is payment of older dues, or credit, and is
expected. The "now only" figures are never shown for a past month, because the pooled oldest-first ledger has no
month-end snapshot. The monthly report therefore prints accrued, waived and collected for the month, and outstanding
only "as of printing".

The fee stays invisible to residents: these functions are staff only, and `quotes.dha_fee` keeps its column grants
(0072).

---

## 6. Quality (Phase 2)

| Metric | Definition |
|---|---|
| Review score | per review `(behaviour + completeness + quality) / 3.0`, from 1 to 5, the same formula as `private.recompute_worker_rating` |
| Average rating | mean review score of visible reviews (`hidden_at is null`) created in the window, with n |
| Rating spread | count of reviews by score rounded to a whole star |
| Would hire again | share of visible reviews with `hire_again` |
| Reports filed | by `created_at`, split by `kind`. `unsafe` is always its own line, at the top |
| Reports resolved | by `resolved_at`, split by `action` (no action, warning, suspend) |
| Time to resolve | `resolved_at - created_at` for reports resolved in the window (median, 90th percentile, n) |
| Open reports now | `status <> 'resolved'` (now only) |
| No-show reports | `kind = 'no_show'`, by `created_at` |
| Late visits | booked jobs with `scheduled_start` in the window and at least 2 hours in the past, where `started_at` is null or more than 2 hours after `scheduled_start`. Split into "started late" and "never started". This is the historical form of the 2-hour rule in `private.overdue_visits()` (0088). |

No-show reports, late visits and closed without a visit are three separate numbers (rule 1.8). A late visit uses the
final agreed start; an earlier time that was later moved is not kept.

---

## 7. Workers and residents (Phase 3)

### 7.1 Workers

| Metric | Definition |
|---|---|
| Registered | `profiles.created_at`, role `worker` |
| Applications submitted | first `submit_for_review` audit row per worker, in the window |
| Newly approved | workers whose **first ever** `approve` decision is in the window. A re-approval after a reopen is not counted again. |
| Rejected / asked for changes / asked to visit HQ | decision rows in the window, by `decided_at` (each decision counts) |
| Active in the window | workers who sent at least one quote (`quotes.created_at`) in the window |
| Workers who completed a job | distinct `accepted_worker_id` over jobs completed in the window |
| Approved now / suspended now | current `verification_status` and `account_status` (now only, labelled so) |
| Suspensions | `account_suspended` audit rows in the window |

**Coverage (now plus the last 30 days):** for each category and phase, the number of approved, active workers (through
`worker_categories` and `worker_areas`) beside the jobs posted in the last 30 days and the jobs that expired without a
booking. A cell with demand and no worker is highlighted. The query is grouped first and joined after, the form measured
at about 20 ms in section 10. The first form, a subquery per cell, took about 700 ms and must not be used.

### 7.2 Top workers (admin only, internal)

Names are visible to staff only. No list is shown to workers or residents. A worker suspended now is left out of the
ranking (owner), but their past jobs, reviews and fees stay in every total.

- **By completed jobs:** ranked by jobs completed in the window. To appear, a worker needs **at least 10 completed jobs
  in all time** (owner). Ties are broken by the higher average rating, then by worker id, so the order never changes
  between page loads.
- **By rating:** a worker needs **at least 5 visible reviews in all time** (owner). Shown: the average rating and the
  number of reviews. **Order (proposal):** a weighted score, `(n * average + 10 * 3.5) / (n + 10)`, so that a few
  perfect reviews cannot beat a long good record. Example: 5 reviews at 5.0 score 4.00; 100 reviews at 4.8 score 4.68,
  so the second worker ranks higher (owner's requirement). A plain average with only the 5-review minimum would rank 5
  reviews at 5.0 above 100 at 4.8. The constant 3.5 and the weight 10 are fixed rather than taken from the platform
  average, so the order is the same on every server and in the tests. Ties: more reviews first, then worker id.
- Each list shows the top 10.

### 7.3 Residents

| Metric | Definition |
|---|---|
| Registered | `profiles.created_at`, role `resident` |
| Newly approved | first `approve` decision in the window |
| Posting residents | distinct `resident_id` over jobs posted in the window |
| New vs returning | returning = posted in the window **and** posted an earlier job before the window |
| Jobs per posting resident | jobs posted / posting residents |

No resident phone, plot, lane or address appears on any analytics screen.

---

## 8. Operations and staff workload (Phase 3; internal, never a public leaderboard)

| Metric, per admin | Source |
|---|---|
| Verification decisions (approve / reject / changes / visit HQ) | `verification_decisions.decided_by` |
| Cancellation requests handled (approved / declined) | `cancellation_requests.decided_by` |
| Reports resolved (by action) | `audit_log` `report_resolved` actor |
| Payments decided (confirmed / rejected) | `dues_payments.decided_by` |
| Office cash recorded | `dues_payments.created_by`, `method = 'office_cash'` |
| Fees waived | `worker_dues.waived_by` |
| Helpline calls logged | `helpline_calls.logged_by` |

**Response times** (average and median, owner; n shown):

| Kind | From | To |
|---|---|---|
| Verification | the latest `submit_for_review` before the decision | `decided_at` |
| Cancellation request | `created_at` | `decided_at` |
| Report | `created_at` | `resolved_at` |
| Dues payment | `created_at` | `decided_at` |

**Pending workload now:** the number waiting and the oldest waiting time for applications, cancellation requests, open
reports and pending payments (the same rules as the dashboard's Needs attention).

The table is sorted by admin name, never by volume, and has no "best" or "worst" wording. A decision whose admin account
was removed shows as "Former staff".

---

## 9. CSV exports (Phase 4)

Six exports (owner): **Jobs, Workers, Residents, Worker dues, Payments, Audit log.** Each one is for the chosen window and
date column from section 3.

**Never exported (owner):** phone numbers, CNIC, email addresses, full residential addresses, plot numbers, lane, OTPs,
codes or any sign-in or session data, document or photo paths, and other sensitive personal information.

| Export | Columns |
|---|---|
| Jobs | job code, status, category, phase, posted, booked, started, completed, cancelled or expired date, outcome bucket (4.2), accepted job value, worker code and name, resident code |
| Workers | worker code, name, verification status, account status, categories, phases, registered, first approved, completed jobs, average rating, visible reviews |
| Residents | resident code, name, verification status, registered, first approved, jobs posted |
| Worker dues | worker code and name, job code, amount, accrued, due, waived date, waive reason |
| Payments | worker code and name, amount, method, status, sent, decided, decided by (staff name) |
| Audit log | time, staff or user code and role, action, table, record id. No `old_data` or `new_data`, because those can hold phone numbers (for example `worker_changed_phone`), and no free-text `reason`. |

Safeguards:

- At most 10,000 rows per export (owner). The reply says when the list was cut, and the file name says "first 10000".
- Database rate limit (owner): 10 exports per admin per hour **(proposal for the number)**, kept in a closed table, refused
  with a clear message.
- Every export writes an audit row (`analytics_exported`: kind, window, row count). No row contents go into the audit.
- The portal builds the file from the rows: UTF-8 with a byte-order mark (so Excel shows Urdu names), and any cell starting
  with `=`, `+`, `-`, `@`, a tab or a carriage return gets a leading `'` (formula injection guard). Unit-tested in the
  admin app.

---

## 10. Performance baseline (measured 8 Dec 2026, before any optimisation)

Measured on the hosted TEST project, inside one transaction that was rolled back (0 rows left afterwards, checked). The
seed had 40,050 jobs over 24 months, 51,771 quotes, 159,737 events, 12,670 reviews, 24,833 dues, 9,000 payments,
1,599 reports, 400 workers and 3,000 residents. Times are the warm median of 3 runs of the draft query, in ms:

| Draft query | Indexes as today | With the trial indexes |
|---|---|---|
| Overview, daily, 31 days | 36 | 36 |
| Jobs funnel, monthly, 24 months | 78 | 77 |
| Time to first quote, 6 months | 96 | 104 |
| Jobs by category, 90 days | 19 | 22 |
| Coverage grid, a subquery per cell | 709 | 795 |
| **Coverage grid, grouped then joined** | **20** | **4** |
| Top workers by jobs, 90 days | 19 | 22 |
| Top workers by rating (weighted) | 14 | 15 |
| Fees, monthly, 24 months | 41 | 41 |
| Outstanding now (`dashboard_fees`) | 98 | 93 |
| Accepted job value, 24 months | 65 | 75 |
| Ratings, monthly, 12 months | 11 | 11 |
| Reports, monthly, 12 months | 1 | 1 |

Trial indexes: `jobs(posted_at)`, `jobs(completed_at)`, `reviews(created_at)`, `worker_dues(accrued_at)`,
`worker_dues(waived_at)`, `dues_payments(decided_at)` and `quotes(job_id, created_at)`.

Conclusions:

- At this size every query is under about 100 ms without new indexes, apart from the per-cell coverage query, which must
  use the grouped form.
- The trial indexes give no gain, so **Phase 1 adds no index and no summary table** (owner rule: measure first). Measure
  again with the real functions, and add an index only when a measurement shows a need.
- Budget: each analytics function under 300 ms on this seed. The seed script lives in the job tmp folder; Phase 1 moves it
  to `scripts/audit/analytics-perf.sql` (rollback only, TEST only, refuses DEV).

## 10a. Load test of the finished functions and migration 0116 (10 and 11 Dec 2026)

Owner, 10 Dec: "test by yourself" the two things never measured (the finished functions on large data, and several staff
at once); then "yes" to finding the cause and building the fix as migration 0116 **on TEST only**.

**Setup.** TEST project only, smallest free Supabase compute (`max_connections` 60, `shared_buffers` 224 MB; the same plan
class as DEV). Seed `scripts/audit/analytics-load-seed.sql` (it commits; 40,000 jobs over 24 months, about 47,000 quotes,
160,000 events, 12,700 reviews, 25,000 dues, 9,000 payments, 1,600 reports, 400 workers, 3,000 residents; DEV has 131
jobs). Timing `scripts/audit/analytics-function-timing.sql` (database time as a verified admin, rolled back). Several staff
at once `scripts/audit/analytics-concurrency.cjs` (real sign-ins of the fake admin, then PostgREST calls from this PC;
`--pause` adds 3 to 8 s between pages). TEST was wiped (`--reset`) after each run.

**Single admin, database time, warm median of 3 runs (ms):**

| Function | Before 0116 | After 0116 |
|---|---|---|
| Monthly report (`admin_analytics_monthly`, one month and the month before) | 3,415 | **411** |
| Analytics Jobs 6 / 12 / 24 months | 566 / 976 / 1,152 | 395 / 673 / 726 |
| Analytics Overview 6 / 12 / 24 months | 962 / 1,484 / 1,598 | 780 / 1,157 / 1,212 |
| Analytics Overview 7 / 30 days | 403 / 488 | 373 / 430 |
| Analytics Money 12 / 24 months | 332 / 377 | unchanged |
| Analytics Workers, Residents, Quality, Staff (any period) | 20 to 205 | unchanged |
| Dashboard (any period) | 183 to 233 | unchanged |
| Jobs list, Dues list (first page) | 256, 251 | unchanged |
| Job page, person page, lists, audit log, search | 1 to 31 | unchanged |
| Exports, 24 months (jobs is 4 MB) | 2 to 515 | unchanged |

**What was slow and why.**
1. The monthly report helper held its four helper calls in CTEs that Postgres inlined into every figure it read, so
   `analytics_jobs` ran about 11 times per month. 0116 makes the CTEs `MATERIALIZED` (each helper runs once).
2. `analytics_jobs` and `analytics_jobs_series` read the cancelled, expired and closed-without-visit events by type and
   date with a full scan of `job_events` (no index on `event_type`). 0116 adds the partial index
   `job_events_outcome_idx (event_type, created_at)` for those four types only.
3. Tried and dropped: rewriting `analytics_jobs` with grouped joins instead of the per-job first-quote lookup (same
   answers, but 5 to 20% SLOWER); switching JIT off (JIT is already off on Supabase).

**Still over the 1 s budget after 0116:** Overview for 12 and 24 months (about 1.2 s). It is the sum of the jobs, money,
quality and people helpers for the period and the period before, plus the fees now. Going lower needs a different design
(for example a daily summary table kept by a trigger or a nightly job), which is the owner's call (section 12 said: no
summary table until a measurement shows the need; this is that measurement).

**Several staff at once (each simulated admin opens Dashboard, Jobs, Workers, Dues, Reports, three Analytics pages and a
job page).** Failures are the 8-second statement limit of the `authenticated` role (error 57014).

| Run | Before 0116 | After 0116 |
|---|---|---|
| 10 admins, 3 to 8 s pause | typical 3.8 s, 30 of 90 failed | typical 0.7 s, 10 of 90 failed |
| 20 admins, 3 to 8 s pause | typical 4.0 s, 64 of 180 failed | typical 4.2 s, 65 of 180 failed |
| 5 admins, no pause | typical 1.0 s, 0 failed | typical 3.5 s, 4 of 90 failed (see below) |
| 10 admins, no pause | typical 8.9 s, 95 of 180 failed | typical 7.9 s, 78 of 180 failed |
| 20 admins, no pause | typical 11 s, 168 of 360 failed | typical 12.3 s, 151 of 360 failed |

The "after" no-pause run started straight after the pause runs; the free compute shares and throttles its CPU under
sustained load, so back-to-back runs are not comparable and the no-pause numbers are noise above 5 admins. What the
test does show: **on the smallest compute, with 40,000 jobs, the database runs out of CPU when about 10 or more staff
open Dashboard and Analytics pages together.** The code fix helps a single request; capacity under load needs a paid
compute size, and this test must be run again on it before release (section 13, A.4).

**Tests.** `supabase/tests/analytics_speed.test.sql` (5 checks: four materialized CTEs, still security definer, the index
exists and is partial, the helper not callable by app roles); proved able to fail on the 0111 definitions without the
index (3 of 5 failed). `admin_analytics.test.sql` (known figures, including the monthly report) passes with 0116. The
new and old functions returned identical JSON for 7 periods (7 days to 24 months, last month, an empty period).
One full run right after a TEST reset reported "1 of 75 file(s) did not pass" (name lost); on 12 Dec all 75 files were
run again one by one with 0116 and all passed, so the failure was not reproduced. **12 Dec: approved by the owner for DEV ("yes"), all 75 pgTAP files passed on TEST one by one (the earlier "1 of 75" did not come back), committed as `d17eae3` and applied on DEV; checked on DEV: index present, 4 materialized CTEs, November monthly report 125 posted = direct count.**

---

## 10b. Overview for 12 and 24 months: the daily table (22 and 23 Dec 2026)

**Built as migration 0141 (`20261222200000_analytics_daily_rollup.sql`), on TEST only; DEV needs the owner's yes.** Same answers and same output shape as before: only the Overview branch of `admin_analytics` reads the table. Setting `analytics_rollup_enabled` (true) set to false goes back to the old calculation at once.

Measured on TEST with the 40,000-job seed (`scripts/audit/analytics-rollup-timing.sql`, middle of 3 runs, ms; every answer was identical):

| Overview | Before | After | After, 30 changed days in the last 60 | After, 30 more changed days spread over 2 years |
|---|---|---|---|---|
| 7 days | 359 | 246 | 361 | 360 |
| 30 days | 446 | 263 | 470 | 471 |
| 12 months | 1,169 | 477 | 636 | **1,957** |
| 24 months | 1,213 | 485 | 646 | **1,930** |

Filling the whole table took 2.3 to 4.7 s; the nightly run with 30 changed days 1.8 s. **Slower than before in one case:** very many old days changed since the last night (last column). That is not expected in normal use, and the next nightly run clears it.

**What differs from the design below:**
- **A changed day is never stale.** Triggers on jobs, quotes, job events, cash, reviews, dues and payments mark the Karachi days a change touches; marked days are calculated live until the nightly run (00:20) stores them again. So there is no "last 45 days". Sunday rebuilds everything.
- **One definition.** `private.analytics_day_metrics` is used to fill the table and for the live days.
- **Always live:** today, people, quality, fees now, cancelled and expired counts.
- No category or phase columns: Overview does not show them.
- Rule: a direct data fix with triggers switched off must be followed by `select private.refresh_analytics_daily(true);`. A new number in Overview goes into `analytics_day_metrics` and `analytics_rollup.test.sql`, which compares 16 periods with the 0111 calculation.

The rest of this section is the study of 22 Dec, kept for the reasons. Measured on TEST (free compute, the 40,000-job seed of 10a, 20,000 of them in the last 12 months), middle of 5 runs, ms. Scripts: `scripts/audit/analytics-overview-parts.sql` and `analytics-jobs-parts.sql`.

| Part of `admin_analytics('overview', ...)` | 12 months: now / before | 24 months: now / before |
|---|---|---|
| **`private.analytics_jobs`** | **360 / 364** | **616 / 49** |
| `private.analytics_money` | 91 / 93 | 141 / 43 |
| `private.analytics_people` | 63 / 76 | 94 / 44 |
| `private.dashboard_fees` (all time) | 94 | 95 |
| `private.analytics_quality` | 32 / 33 | 53 / 14 |
| `private.analytics_jobs_series` (chart) | 42 | 58 |
| Sum of the parts | about 1,250 | about 1,210 |

The seed holds only 24 months, so "24 months, before" is nearly empty. With four years of real data expect about 1.8 s (estimate).

**The slowest path is `analytics_jobs`: about 60% of the page.** It runs twice (this period and the one before) and looks up every posted job separately. No single lookup dominates (12 months, one run of the function 320 ms in this measurement):

| Piece | ms |
|---|---|
| First quote of each job (`min(quotes.created_at)`) | about 65 |
| "Closed without a visit" of each job (`job_events`) | about 40 |
| Reviewed / paid, for each job | about 30 / 13 |
| Booking speed and booked in the period (join to `quotes`) | about 27 and 25 |
| Category and phase lists, **calculated and then thrown away by Overview** | about 30 (60 for 24 months) |
| Medians, 90th percentiles and the rest | the remainder |

**Small fix possible without a table:** let Overview skip the category and phase lists. It saves about 60 ms of 1,250 (5%): worth doing with the next Analytics change, not on its own.

### Design: one small table per day
```sql
create table private.analytics_daily (
  day          date not null,              -- Karachi day
  metric       text not null,              -- 'posted', 'completed', 'cohort_cancelled', 'fee_accrued', 'rating_sum', ...
  category_id  smallint not null default 0, -- 0 = not split by category
  phase        smallint not null default 0, -- 0 = not split by phase
  amount       numeric not null default 0, -- a count or rupees; can be added up
  samples      numeric[],                  -- only the speed metrics: the seconds of each job, for exact medians
  refreshed_at timestamptz not null default now(),
  primary key (day, metric, category_id, phase)
);
revoke all on private.analytics_daily from public, anon, authenticated, service_role;  -- read only through admin_analytics()
create table private.analytics_daily_state (only boolean primary key default true check (only), complete_through date not null, refreshed_at timestamptz not null);
revoke all on private.analytics_daily_state from public, anon, authenticated, service_role;
```
- **Which day a number belongs to** follows section 3: event numbers on the day of the event, cohort numbers (outcome, funnel, speed) on the day the job was **posted**.
- **Not in the table, always live:** active workers and residents (one person on two days must count once; daily counts cannot be added), and the all-time fees of `dashboard_fees`. A median cannot be calculated from daily medians, so `samples` keeps the values.
- **Nightly refresh:** `private.refresh_analytics_daily(p_from date, p_to date)`: security definer, empty `search_path`, closed to every app role; deletes and re-inserts the days in one transaction under an advisory lock, then moves `complete_through`. Cron `dw-analytics-daily` at `20 19 * * *` UTC = **00:20 Karachi**.
- **Old days change later:** a job posted three weeks ago completes today, a review is hidden, a due is waived. So each night refreshes the last 45 days, and each Sunday everything.
- **Today is live:** days up to `complete_through` come from the table; everything after it, always including today, from the present functions, and the two are added. If the job did not run for some nights, the live part simply grows: slower, never wrong. If the table is empty, everything is live.
- **Switch:** an `app_settings` value (off at first), so going back needs no migration.
- **Tests:** pgTAP: table and live answers are identical for all periods on the same data; a late completion, a hidden review and a waived due are right after a refresh; the Karachi midnight; a missed night; two refreshes at once; no app role reads the table. System status (0136) already shows a late or failed `dw-*` job.
- **Expected:** Overview about 0.3 s for any long period (fees 94 and people 139 stay live). An estimate, not a measurement.
- **Cost:** there is a second place where every metric is defined, and each metric change must change both.

### Which one, and when
| | Bigger Supabase compute | Daily table |
|---|---|---|
| Helps | **every** page and both apps, also many staff at once | only long Analytics periods |
| Work and risk | a setting and a short restart; a monthly cost | a migration, tests, two definitions to keep equal |
| Solves "10 staff at once" (10a) | yes, that is a CPU limit | only partly: Dashboard and lists stay live |

**Recommendation of 22 Dec (the owner then asked for the table): do nothing now** (DEV has under 200 jobs). For launch choose the compute size first and repeat the 10a tests on it. Build the daily table only if, **on the production compute**, Overview for 12 months takes more than 1 second for one admin (middle of 5 runs), or Analytics pages hit the 8-second limit (error 57014) in normal use. On the free compute 1 second is reached at roughly 1,300 to 1,500 posted jobs a month; look at this again when a month passes 1,000 jobs.

---

## 11. pgTAP test plan

All files run on the hosted TEST project (`node scripts/test-db-hosted.cjs --only <name>`). Each test runs as the app role
(`set local role authenticated` with JWT claims for a verified admin, worker, resident or anon), never as the owner role.
The `quotes` column grants (0087) caught a bug only that way. Fixtures use **custom windows in 2021**, so nothing else on
TEST and no `now()` can change the expected answers. Rolling ranges are tested through `private.analytics_window(...,
p_now)`.

**Proved able to fail:** before a file is accepted, it is run once against a deliberately wrong version of the function
(listed per file as "must catch"), and the failing assertion is noted in the commit message.

### `analytics_access.test.sql` (every phase adds its functions)
- Every `admin_analytics_*` function refuses anon, a resident, a worker, a password-only admin, and an admin verified 49
  hours ago (`42501`). It answers for an admin verified 47 hours ago.
- `private.analytics_*` helpers are not executable by `anon` or `authenticated`.
- Every function is `security definer`, `stable` and has `search_path = ''` (catalog check).
- Must catch: a function without the `is_admin()` check.

### `analytics_windows.test.sql` (Phase 1)
- 2021-03-14 18:59:59 UTC falls on 14 March; 19:00:00 UTC falls on 15 March (Karachi).
- 2021-03-31 18:59:59 UTC falls in March; 19:00:00 UTC falls in April.
- Weeks start on Monday (Karachi). 31 days are shown by day, 32 by week, 12 months by month; 731 days are accepted and 732
  refused.
- Refused: `custom` before 2020-01-01, from after to, and garbage values (`22023`).
- The previous period has the same length and ends at `from`; `prev_month` compares with the calendar month before it.
- A window with no data returns every bucket, with zeros.
- Must catch: bucketing in UTC, and a series that skips empty days.

### `analytics_jobs.test.sql` (Phase 1)
Fixture: 12 jobs in March 2021, one February job completed in March, and one draft.
- Posted = 12 (the draft and the February job are left out). Completed in March includes the February job.
- A job with **no `job_events` at all** is still counted as posted and completed (proves the columns, not the events,
  are read).
- The outcome buckets add up to posted. Cancelled, closed without a visit and expired without a booking land in
  separate buckets.
- A booked job that was cancelled later counts in the funnel as booked.
- Time to first quote over gaps of 1, 2, 3, 4 and 10 hours: median 3 h, 90th percentile 7.6 h, n = 5. With 4 values the
  answer is `null`.
- The dashboard's completed count equals the analytics count (after the Phase 1 dashboard fix).
- Must catch: completion read from `job_events`, and a `closed_no_visit` job counted as plain expired.

### `analytics_money.test.sql` (Phase 2)
- A due of Rs 1,000 accrued in March and waived in April: March shows accrued 1,000 and waived 0; April shows accrued 0
  and waived 1,000.
- A payment sent on 31 March at 23:00 Karachi and confirmed on 1 April counts as collected in April. Pending and rejected
  payments are never counted as collected; rejected appears in its own line.
- Accepted job value equals the accepted quote's `total` (materials included). A `not_selected` quote and a replaced
  worker's earlier quote are left out.
- Outstanding now equals `private.dashboard_fees()->'outstanding'`.
- No reply field adds accrued, collected, waived and outstanding into one number (key check on the JSON).
- Must catch: collected dated by `created_at`, and waived dues subtracted from accrued.

### `analytics_quality.test.sql` (Phase 2)
- A hidden review is left out. The average equals the mean of `(b + c + q) / 3`.
- A report resolved in March but filed in February counts as resolved in March, with the right resolution time.
- A visit 3 hours past its start that never started counts as "never started"; a visit started 1 hour late is not late;
  one started 3 hours late counts as "started late". A `no_show` report is counted on its own line.
- Must catch: hidden reviews included, and late visits merged with no-show reports.

### `analytics_workers.test.sql` (Phase 3)
- A worker approved in March and suspended in April still counts as newly approved in March.
- A worker approved, reopened and approved again counts once (on the first approval).
- Ranking: 2 reviews at 5.0 are not listed; 5 reviews at 5.0 rank **below** 100 reviews at 4.8; a suspended worker is
  not listed but their jobs stay in the totals; 9 completed jobs are not listed, 10 are; ties keep a stable order.
- Returning residents: a resident whose first job was in February and second in March counts as returning in March.
- Must catch: approval counted from the current status, and a plain-average rating order.

### `analytics_staff.test.sql` (Phase 3)
- Two admins with known decisions: exact counts per admin and kind.
- Response times of 1, 2, 3, 4 and 10 hours: average 4 h and median 3 h. The verification clock starts at the latest
  submission before the decision.
- Pending workload equals the dashboard's attention counts.
- Must catch: verification time measured from `profiles.created_at`.

### `analytics_exports.test.sql` (Phase 4)
- No export's column list contains `phone`, `cnic`, `email`, `plot`, `lane`, `address`, `old_data`, `new_data`, `otp`,
  `token` or `path`.
- 10,001 matching rows return 10,000 and `truncated = true`.
- The 11th export within an hour is refused, and a different admin is not affected.
- Every export writes exactly one `analytics_exported` audit row with the row count.
- Must catch: the phone number in the Workers export, and an export without an audit row.

### `analytics_monthly_report.test.sql` (Phase 4)
- A March 2021 fixture with a known answer for every line of the report (jobs posted, completed, completion rate, fees
  accrued and collected, new approved workers, new residents, average rating, cancellation rate), plus February for the
  comparison.
- Every number matches the matching analytics function for the same window. The report never computes on its own.

Admin app unit tests (node --test): the CSV formula guard, the byte-order mark, the DEV-banner check, the number and
percent-change formatting ("new" when the previous value is 0), and "Too few to measure".

---

## 12. Open points for the owner (all DECIDED 9 Dec 2026: the owner accepted every proposal below; built as written)

1. **Rating order** (7.2): the weighted score with a fixed 3.5-star prior of weight 10. A plain average with only the
   5-review minimum would not meet your "2 reviews at 5 stars must not beat 100 at 4.8" rule once the reviews reach 5.
2. **"At least 10 completed jobs"** read as all time, with the ranking itself by jobs in the chosen window (most windows
   are too short for 10 jobs).
3. **Dashboard fix** (section 2): switch "Jobs completed" and "Completed today" to `completed_at`.
4. **Exports:** lane, email, payment transaction reference and the audit log's free-text reason are left out as
   sensitive. Say if any of them should be included.
5. **Export rate limit:** 10 per admin per hour.
6. **Sidebar name:** "Analytics" (the word "Reports" already means complaints in the portal), with the printable
   "Monthly report" inside it.

## 13. Production release checklist and rollback (written 9 Dec 2026; nothing here is approved yet)

Analytics runs only on DEV and TEST today. **No production Supabase project exists yet**, so "check against production"
cannot be done until it does. Every step below that touches production needs the owner's explicit yes in chat
(owner rule of 8 Dec: no production migration, data change or deploy without approval).

**A. Before the release (on the production project, read-only)**

1. `supabase migration list` on production: every migration up to and including 0110 must be applied, in order. Analytics
   reads objects from many earlier migrations, not only its own:
   - tables `jobs`, `quotes`, `job_events`, `profiles`, `categories`, `worker_areas`, `worker_categories`, `worker_details`,
     `verification_decisions`, `cancellation_requests` (0001 to 0017), `reviews`, `reports`, `cash_records`,
     `service_areas`, `audit_log`, `helpline_calls`, `worker_dues`, `dues_payments` (0071 onwards);
   - functions `public.is_admin()` (the 2-day rule of 0110), `private.dashboard_fees()` (0094) and
     `private.overdue_visits()` (0094, last changed by 0106); `public.admin_dashboard` (0103) is replaced by 0112;
   - the `closed_no_visit` job event (0088) and `jobs.completed_at`.
2. Run the same drift check as on 6 Dec: the five read views must have `security_invoker = false` (DEV had drifted).
3. Check that pgTAP passes on TEST at the same migration set as production (`node scripts/test-db-hosted.cjs`, all files,
   including `admin_analytics`, `admin_dashboard*`, `tenant_isolation`).
4. Time `admin_analytics` for every section on production-sized data (baseline: sections 10 and 10a; budget under 1 s
   each), and run `scripts/audit/analytics-concurrency.cjs --pause` against a copy at the production compute size: on
   the smallest free compute 10 staff at once already hit the 8 s limit (section 10a).

**B. Release order (each step needs the owner's go)**

1. Apply 0111, 0112, 0114, then 0116 (`20261211100000_analytics_speed.sql`, the speed fix) to production (0113 is the
   worker verification workflow, a separate feature; it may go with them only if that feature is also approved).
2. Check grants: the 16 `private.analytics_*` helpers callable by nobody; `admin_analytics`, `admin_analytics_monthly`
   and `admin_analytics_export` executable by `authenticated` only (each refuses a non-admin with 42501), none by `anon`.
3. Deploy the portal build that matches (standalone `main` at or after `485e633`), pointing at production.
4. Smoke test signed in: each section on 30 days, one custom range, the monthly report, one export (row count and header).
   The "Development data" banner must NOT show (it appears only for the DEV project ref).
5. **Print / Save as PDF:** open Monthly report, press "Print or save as PDF", check that the sidebar, buttons and
   month links are hidden and the table fits the page. (Not yet done by hand on DEV either: the browser test tools cannot
   open the print dialog.)

**C. Rollback**

- **Portal:** Vercel "Instant rollback" to the previous deployment, or `git revert` the analytics commits on standalone
  `main`. The rest of the portal does not depend on Analytics; only the sidebar entry and `/analytics` go away.
- **Database:** everything Analytics added is read-only functions, no tables and no data, so removing it loses nothing:
  - undo 0114 and 0111: `drop function` the three `public.admin_analytics*` functions and the 16
    `private.analytics_*` helpers (do this together with the portal rollback, or the page shows "could not be loaded");
    never undo 0114 alone by re-running the 0111 export, because that brings back the free-text `waive_reason`;
  - undo 0112: re-run the `admin_dashboard` definition from 0103 (`20261205170000_dashboard_date_filters.sql`). The
    dashboard then counts completed jobs from `job_events` again (the old, lower count).
  - undo 0116: `drop index public.job_events_outcome_idx;` and re-run the `analytics_month_report` definition of 0111.
    Each half is safe on its own; only the speed changes (the answers are the same);
  - The audit rows written by exports (`analytics_exported`) stay; they are history, not configuration.
- Write each rollback as a new migration file (never edit or delete an applied one), tested on TEST first.

## 19 Dec 2026: period labels

The Analytics period "30 days" is a calendar window and is now labelled "Last 30 calendar days"; the Dashboard period is rolling and is labelled "Last 30 days (rolling)". Only the labels changed (owner decision); both calculations are unchanged, so the two figures can differ slightly.
