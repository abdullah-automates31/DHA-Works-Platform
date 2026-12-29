# DB and Mobile API Design (draft for Shariq Bhai's review)

Status: **design draft; the worker auth change was implemented on 30 Oct 2026.** Scope agreed with Shariq on 25 to 26 Oct: design the database and the **mobile-app APIs** first, then build the mobile apps, then the admin portal. This doc supersedes the claim-lock parts of [DATA-MODEL.md](DATA-MODEL.md) and [ARCHITECTURE.md](ARCHITECTURE.md); see [DECISIONS.md](DECISIONS.md). Source for screens: `DHA-Works-UI/` (`SPEC.md` + screenshots), read screen by screen on 26 Oct.

Conventions: "API" on Supabase means (a) **RPC** = a Postgres function called with `supabase.rpc()` for every write that changes state, and (b) **reads** = PostgREST queries on tables/views, protected by RLS. Apps never update status columns directly.

## 1. Business model in one paragraph

A verified resident posts a job. Approved workers whose category and phase match see it, mark interest (and may call the resident), then send a quote (labour, materials, other, visit window). The resident compares quotes and accepts one; all other quotes become "not selected". Visit is scheduled, worker starts and finishes, then **both sides record the cash amount**; matching amounts close the job, different amounts flag it `disputed` for staff. The resident then rates the worker. Staff verify every worker and resident and handle reports.

## 2. Job state machine

```
draft -> open -> interested -> quoted -> accepted -> scheduled -> in_progress -> completed -> cash_collected -> reviewed
                                                                   \-> disputed (from in_progress onward)
           open|interested|quoted -> expired (24h, system);  any of open|interested|quoted -> cancelled (resident);  any non-final -> cancelled (staff, with reason)
```

| Transition | RPC | Caller | Guard | Side effects |
| --- | --- | --- | --- | --- |
| draft -> open | `post_job` / `publish_job` | resident (approved) | required fields, 1 to 6 photos | notify matching workers |
| open -> interested | `express_interest` | worker (approved, matches category + phase) | job status open/interested/quoted | notify resident; count updates |
| (stage recompute) | internal `recompute_job_stage` | system | before accepted: no live interest = open; live interest, no live quote = interested; any live quote = quoted | |
| -> quoted | `submit_quote` | worker with interest | job not yet accepted; no other live quote by this worker | notify resident |
| quoted -> accepted/scheduled | `accept_quote` | owning resident | job in (interested, quoted); quote status sent; **row-locked, single transaction** | accepts this quote, marks every other sent quote `not_selected`, sets accepted worker and schedule from quote, notifies all |
| open (or interested/quoted) -> scheduled | `accept_job` (6 Nov, claim-and-lock) | approved, active worker matching the job's trade and phase | job in (open, interested, quoted), not expired, no accepted worker, the worker has no `rejected` quote on it; **row-locked, single transaction** | inserts the worker's quote as `accepted` (labour, materials, note), marks any older `sent` quotes `not_selected` (and tells those workers), sets accepted worker and the schedule, replaces a stale `cash_records` row with `agreed_amount` = the total, notifies the resident (`job_accepted`) |
| (reject) | `reject_quote` | owning resident | quote sent | reason stored; **that worker cannot quote this job again (provisional)**; job stays open to others; recompute stage |
| (revision, **MVP 2, not built in MVP 1**) | `request_revision(job_id, items, reason)` | accepted worker | job scheduled or in_progress; fewer than 2 approved/pending revisions for the job; after start, reason required and only for additional work | new `quotes` row (`revision_of`, `revision_no`, status `revision_pending`); notify resident |
| (revision, **MVP 2**) | `approve_revision`, `reject_revision` | owning resident | revision pending | approve: new quote becomes the agreed one, old one `superseded`, `cash_records.agreed_amount` updated; reject: original quote stands (rejected revision still counts toward the limit) |
| (withdraw) | `withdraw_quote`, `withdraw_interest` | worker | before accepted | recompute stage |
| scheduled -> in_progress | `start_job` | accepted worker | | |
| in_progress -> completed | `complete_job(job, bill_path)` | accepted worker | | material bill photo required when the accepted quote has materials above 0 (confirmed by Shariq, 3 Nov; the quote itself carries only the itemised list and estimate); prompts both for cash |
| completed -> cash_collected | `record_cash_worker` | worker | job completed; write-once | closes the job at once (worker-only cash, Shariq 9 Nov). The gap against the quote stays on `cash_records`. `confirm_cash_resident` is retired and refuses. A price difference never disputes a job (Shariq, 27 Oct) |
| cash_collected -> reviewed | `submit_review` | resident | one per job | updates worker rating; mean score below 3 also files a system-generated `poor_work` report |
| -> cancelled | `cancel_job` | resident before accept; staff later (admin phase) | reason | notify workers who quoted |
| -> disputed | no longer set by cash mismatch; `disputed` stays in the enum, unused for now. `file_report` flags the job (`under_review_reason`) without changing status | either party | job from scheduled onward | staff alert |

Recommendation (needs Shariq): `accept_quote` moves the job straight to `scheduled` because every quote carries a visit window, so `accepted` is never visible to users. Keep `accepted` in the enum (SPEC lists it) but treat it as transient.

Every transition function: checks caller role and current status, updates, writes `job_events` (the timeline shown in both apps and admin) and `audit_log`, all in one transaction. Quote `total` is computed in the database, never trusted from the client.

## 3. Tables

### Identity and verification
| Table | Fields |
| --- | --- |
| `profiles` | id (= auth.users.id), role (`resident`, `worker`, `admin`), full_name, email, phone, gender, date_of_birth, cnic, verification_status (`pending`, `approved`, `needs_changes`, `visit_hq`, `rejected`), verification_reason, account_status (`active`, `suspended`), avatar_path, locale. One sign-in identifier = one role (accounts separate). The worker's auth identifier is `auth.users.phone`; `profiles.email` is nullable for phone-only accounts. |
| `resident_details` | profile_id, default_address_id |
| `addresses` | id, resident_id, label, phase (1 to 8), lane, plot_no, floor, is_default (design: "My addresses 2") |
| `worker_details` | profile_id, experience_years, visit_fee, voice_intro_path, available_today, rating_avg, rating_count, jobs_done (maintained by triggers) |
| `worker_categories` | worker_id, category_id (join table: onboarding says "pick every trade", profile says one category; schema supports both) |
| `worker_areas` | worker_id, phase |
| `worker_references` | worker_id, name, phone, address (alternative to police certificate: "2 references from DHA residents") |
| `verification_documents` | id, profile_id, doc_type (`cnic_front`, `cnic_back`, `utility_bill`, `police_cert`, `profile_photo`, `voice_intro`), storage_path, uploaded_at |
| `verification_decisions` | id, profile_id, decision, reason (shown to the user), checklist (jsonb), decided_by, decided_at |

### Catalogue and settings (admin-editable)
`categories` (id, name, subtitle, active, sort), `service_areas` (phase 1 to 8, active), `app_settings` (key/value: `helpline_number` (empty until DHA confirms), `helpline_enabled` = false, `report_window_days` = 7, `review_window_days` = 7, `top_rated_min_jobs` = 10, `top_rated_min_rating` = 4.5, `stuck_scheduled_hours` = 24, `stuck_in_progress_hours` = 48, `stuck_cash_hours` = 48, `job_expiry_hours` = 24). Categories are rows, not an enum, because staff add them in Settings.

### Jobs and quotes
| Table | Fields |
| --- | --- |
| `jobs` | id, code (`DW-2043`, from a sequence), resident_id, category_id, address_id, phase, lane (workers see these before acceptance), title, description (max 1000), urgency (`asap`, `scheduled`), preferred_date, window_from, window_to, voice_note_path, status, accepted_quote_id, accepted_worker_id, scheduled_start, scheduled_end, started_at, completed_at, stuck_since, stuck_reason, under_review_reason, cancelled_by, cancel_reason, created_at, updated_at |
| `job_private` | job_id, plot_no, floor, resident_phone. Readable only by the owner, the accepted worker and staff. Nothing here is visible before a quote is accepted. |
| `job_photos` | job_id, storage_path, sort (max 6) |
| `job_views` | job_id, worker_id (unique) for "4 workers viewed" |
| `job_interests` | job_id, worker_id, created_at, withdrawn_at. Unique per job + worker |
| `quotes` | id, job_id, worker_id, labour, materials, materials_note, other_amount, other_note (required when other > 0), total (computed), visit_start, visit_end (day + 2-hour window), note, status (`sent`, `accepted`, `rejected`, `not_selected`, `withdrawn`, `superseded`, `revision_pending`), reject_reason, revision_of, revision_no. **A sent quote is immutable**; changes are new rows. Partial unique index: one `sent` quote per job + worker. |
| `job_events` | id, job_id, event_type, actor_id, payload, created_at (drives the timeline) |
| `cash_records` | job_id (unique), agreed_amount (accepted quote total), worker_amount, worker_reason, worker_recorded_at, resident_amount, resident_confirmed_at, matched, quote_difference (final amount minus agreed). Each side's amount is write-once. |

### Reviews, reports, notifications
| Table | Fields |
| --- | --- |
| `reviews` | job_id (unique), resident_id, worker_id, behaviour, completeness, quality (1 to 5 each), hire_again, comment. **Private to the customer, stars only for the worker (changed 1 Dec 2026, migration 0090)**: the table and its row-level security are unchanged, so a worker still cannot read it. The worker reads only through `my_reviews()`, which returns month and year, the three star scores, hire-again and the broad trade, never the comment, the customer, the job or an exact date, and never a hidden review. |
| `reports` | id, code (`RP-0412`), job_id, reporter_id, against_id, reporter_role, kind (`unsafe`, `cash_price`, `no_show`, `poor_work`, `rude_damage`, `other`), reason_text, status (`new`, `in_review`, `resolved`), assigned_to, action (`no_action`, `warning`, `suspend`), action_reason, created_at |
| `report_photos`, `report_notes`, `report_calls` | evidence, staff notes, call tracking for unsafe cases (who was called, when, outcome) |
| `notifications` | id, user_id, type, job_id, payload, read_at, created_at |
| `device_tokens` | user_id, push_token, platform |
| `cancellation_requests` | id, job_id, requester_id, reason, status (`pending`, `approved`, `declined`), decided_by, decided_at, decision_note (after acceptance; staff decide) |
| `audit_log` | actor, action, table_name, record_id, old, new, reason, created_at. Append only. |
| `staff_invites` | email, invited_by, status (admin phase) |

Report kind mapping from the two apps: customer reasons (unsafe, worker did not show, incomplete or poor, asked more cash, rude or damage) and worker reasons (customer rude, felt unsafe, not at home, refused to pay, other) both map onto the `kind` values above; the raw choice is kept in `reason_text`.

## 4. Mobile API contract

Reads are RLS-filtered queries; writes are RPCs. Names are proposals.

### Shared
| API | Type | Used by |
| --- | --- | --- |
| Sign in and sign out | Supabase Auth: worker uses phone + WhatsApp OTP (`signInWithOtp({ channel: 'whatsapp' })`, then `verifyOtp({ type: 'sms' })`); C01 email/Google is planned, not built | C01, W01 |
| `register_profile(role, fields)` | RPC | C02, W02 |
| `get_my_profile`, `update_my_profile` | read / RPC | C17, W16 |
| `upload_verification_document(type)` | Storage signed upload + insert | C03, W03 |
| `submit_for_review()` | RPC; sets `pending` | C03, W03b |
| `list_notifications`, `mark_notifications_read` | read / RPC | C16, W15 |
| `register_device_token` | RPC | both |
| `get_app_settings` (helpline, report window, categories, phases) | read | both |
| `file_report(job_id, kind, text, photos)` | RPC | C14, W14 |
| `get_job_timeline(job_id)` | read of `job_events` | C13, W12 |

### Resident (customer app)
| API | Type | Screens |
| --- | --- | --- |
| `list_categories_with_nearby_counts` ("412 pros nearby") | read / view | C05 |
| `save_job_draft`, `post_job`, `update_job` (open only), `cancel_job` | RPC | C10, C11 |
| `list_my_jobs(filter: active/completed/all)` with stage, quote count, lowest quote, viewed count | view | C05, C11 |
| `list_quotes(job_id)` with worker name, rating, jobs done, years, price, start slot; sort lowest / top rated / soonest | view | C19 |
| `get_quote(quote_id)` breakdown | read | C12 |
| `accept_quote`, `reject_quote(reason)` | RPC | C12 |
| `revise_quote(quote_id, labour, materials, materials_note, note, visit_start, visit_end)` | RPC (worker, once per quote while `sent`; 0044) | W10 change mode |
| ~~`confirm_cash_resident(job_id, same_or_amount)`~~ | RPC, retired 9 Nov (refuses) | ~~C20~~ |
| `submit_review` | RPC | C15 |
| `list_addresses`, `upsert_address` | read / RPC | C03, C10, C17 |

### Worker (worker app)
| API | Type | Screens |
| --- | --- | --- |
| `set_my_areas(phases)`, `set_my_categories`, `set_available_today` | RPC | W05, W16 |
| `list_open_jobs(sort: newest/urgent)` matching category + phase, excluding mine | view | W06, W07 |
| `get_job_for_worker(job_id)` photos, description, voice note, interested count | read | W08 |
| `express_interest`, `withdraw_interest` | RPC | W08 |
| `submit_quote(...)` , `withdraw_quote` | RPC | W10 |
| `list_my_jobs(filter)` and today's jobs | view | W06, W11 |
| `start_job`, `complete_job` | RPC | W12 |
| `record_cash_worker(amount, reason)` | RPC | W13 |
| `get_my_earnings(week)` ("Rs 38,500 cash this week"), own average rating and jobs done | view | W16 |

### Cancellation requests (both apps, after acceptance)
| API | Type | Used by |
| --- | --- | --- |
| `request_cancellation(job_id, reason_code, details)` | RPC | new screens C22 and W18 |
| `withdraw_cancellation_request(request_id)` | RPC | C22, W18 |
| `get_cancellation_request(job_id)` and the derived `cancellation_pending` flag on job reads | read | job status screens |

Out of the first API cut: quote revisions (MVP 2), direct booking (C06 to C09, W09), chat, saved workers, helpline log, dashboards, review list screens.

## 5. Row-level security summary

| Data | Resident | Worker | Admin |
| --- | --- | --- | --- |
| own profile | read, limited update (no role/status columns) | same | all |
| `jobs` | own jobs | open/interested/quoted jobs matching their category + phase while approved and active; jobs they have interest in or won | all |
| `job_private` | own | only the accepted worker, after acceptance | all |
| `quotes` | quotes on own jobs | own quotes only (never competitors') | all |
| `job_interests` | counts only via view | own | all |
| `reviews` | write once for own cash-collected job; read own | **no access** (aggregate only) | all |
| `reports` | own | own | all |
| `verification_documents`, identity bucket | own upload, no read-back after submit | same | read |
| `audit_log` | none | none | read; nobody can update or delete |

Unapproved or suspended users can read their own profile and status but cannot post, quote, accept or see the feed. Approval status checks live in RLS helper functions, not in the apps.

## 6. Storage (private buckets, signed URLs only)

`identity` (CNIC, utility bill, police certificate), `job-media` (photos, voice note), `worker-media` (profile photo, voice intro), `report-media`. Path prefix is the owner's user id so policies can check ownership. Free tier gives about 1 GB, so apps must compress images before upload and limit voice clips (job voice note and worker intro are 14 to 30 seconds in the designs).

## 7. Background jobs and notifications

- DB triggers write `notifications` rows for: new matching job, quote received, quote accepted, quote not selected, scheduled reminder, cash recorded, rating reminder, account verified, report received. An Edge Function sends push via Expo (still the only Edge Function for the mobile phase).
- `pg_cron`: expire jobs not accepted within 24 hours (hourly sweep, reminder at 20h), flag stuck jobs (see section 9, item 15), send rating reminders. Drafts are not purged. Both are available on the free tier.
- Unsafe reports trigger an immediate staff alert row now; the admin UI shows it later.

## 8. Free-tier constraints that shape the build

- Only two free projects: use **local Supabase (Docker)** for development and one hosted project as the shared environment. Prod needs the upgrade.
- Free projects pause after inactivity and have no point-in-time backups. **We create our own backups (decided 27 Oct):** daily `pg_dump` plus a copy of the storage buckets, encrypted, kept outside Supabase, with a tested restore. Do not hold real resident or CNIC data until the first restore has been tested.
- Built-in auth email is heavily rate limited: use a custom SMTP provider before inviting testers to the resident/admin apps (Google sign-in avoids it). The worker app no longer sends auth email; production worker auth uses Twilio or Twilio Verify with a WhatsApp sender, not an ordinary SMS gateway.
- Migrations only through `supabase/migrations`; seed data (categories, phases, settings) in `supabase/seed.sql`.
- Test with pgTAP: each transition, the accept-quote race (two concurrent accepts), cash match/mismatch, and every RLS row above.

## 9. Mismatches and questions for Shariq (also in OPEN-QUESTIONS.md)

1. ~~Worker category: one or many?~~ **Decided 26 Oct (Shariq): several.** `worker_categories` join table stays; the worker profile and admin Settings screens must be changed from "one category" to multi-select, and a worker sees jobs in any of their categories.
2. ~~Distance filter~~ **Decided 26 Oct: out of the MVP.** Matching stays category + DHA phase, no GPS. The W07 "how far will you travel" sheet, km labels and "Nearest" sort are removed from the app build; the feed sorts by newest and urgent first.
3. ~~Job expiry~~ **Decided 26 Oct: open jobs expire after 24 hours** from posting; residents can repost with one tap (copies the job); accepted jobs never expire. Implementation: an unaccepted job becomes `expired` (side state), its live quotes become `expired`, workers are notified, resident reminded at 20h; hourly pg_cron sweep.
4. **Quotes after a rejection: no re-quote** (decided by user 26 Oct; mention to Shariq since the design copy differs). A worker whose quote was rejected cannot quote the same job again; other workers still can. `submit_quote` refuses when that worker already has a `rejected` quote on the job. This differs from the design: C12 says "If you reject it, he can send a new quote" and the reject sheet says "This helps Usman send a better quote"; that copy must change. Revisions are a separate rule, see 14 below.
5. ~~Phone and address visibility~~ **Confirmed by Shariq 26 Oct (11:33 PM):** the resident's phone and full address (house number, floor) are shown **only after the resident accepts a worker's quote**, to protect privacy and discourage deals outside the platform. Before acceptance workers see only phase and lane. This **replaces** my earlier call-first choice. Consequences: no `get_job_contact`; workers quote without calling first, so the quote's scope note and visit window must carry the detail; the resident also sees a worker's phone only after accepting. Design copy to change: W06/W07 "Call, then quote", the Call buttons before acceptance, and C12 "Usman set this price after talking to you".
6. ~~`accepted` vs `scheduled`~~ **Decided 26 Oct: yes**, accepting a quote goes straight to `scheduled` (the quote carries the visit window). `accepted` stays in the enum, unused for now.
7. ~~Draft jobs~~ **Decided 26 Oct (user): yes.** `draft` is a status before `open`. Residents can create, edit and delete their own drafts; drafts are invisible to workers (RLS), send no notifications, and do not expire. Posting (`post_job`) validates required fields and moves the draft to `open`, which starts the 24-hour clock. Adds `delete_draft` to the resident APIs.
8. ~~Reports window~~ **Decided 26 Oct (user):** `file_report` is allowed only to the job's resident or accepted worker, from `scheduled` through `report_window_days` (setting, default 7) after `completed_at`. Not before scheduled. After the window, new reports are blocked but staff can still review, update and resolve existing ones. The window is read from `app_settings`, so staff can change it in admin Settings.
9. ~~Voice recordings~~ **Decided 26 Oct (Shariq): in the MVP.** Both the job voice note (resident) and the worker voice intro are built. Needs `voice_note_path` and `voice_intro_path` (already in the schema), a `worker-media`/`job-media` upload limit (about 30 s, compressed), and storage budgeting on the free tier.
10. ~~Category list~~ **Decided 26 Oct (user):** one list everywhere, seeded in `supabase/seed.sql` and managed in the `categories` table (admins enable/disable, never hardcoded in apps): Plumbing, Electrical, AC & Refrigeration, Carpentry, Painting, Cleaning, Welding & Ironwork, General Handyman. Design changes needed: customer Home (add Welding & Ironwork and General Handyman; the "Others" tile is replaced by General Handyman), worker onboarding and profile category pickers, admin Settings (add Cleaning and the two new ones).
11. ~~Chat~~ **Decided 26 Oct (user): out of the MVP.** Workers and residents talk by phone; no `messages` table, no chat bucket, no chat Realtime channels. Phone numbers are revealed per the visibility rule (item 5).
12. ~~Cash rules~~ **Decided 26 Oct (user):** resident and worker each enter the amount paid, in either order. Equal amounts close the job (`cash_collected`) even if different from the accepted quote; the difference is stored in `cash_records.quote_difference` (and an event is logged) so staff can see it. Different amounts set `disputed` and create a `cash_price` report; the job never closes automatically. **Entries are immutable after submission** (no UPDATE policy; corrections only through staff dispute resolution, built in the admin phase). Stored for audit: accepted quote, both amounts, both timestamps. Matching entries show both parties agree on the reported payment; they do not prove the payment happened.
14. **Quote revisions are MVP 2, not MVP 1 (Shariq, 26 Oct).** MVP 1 has no revision RPCs, no `revision_pending` status and no revision screens; a sent quote is final. If the price changes on the day, the worker records the different cash amount with a reason and the resident approves or disputes it (existing W13/C20 flow). The rules below are kept for MVP 2 and are the plan then: max 2 per job; allowed before work starts; allowed after start only for unexpected additional work with an explanation and updated itemised prices; nothing is final until the resident explicitly approves; every version is kept (`quotes` rows chained by `revision_of`). A rejected revision still counts toward the limit.
13. ~~Report outcomes~~ **Decided 26 Oct (user):** a report is resolved with one of `no_action`, `warning`, `suspend` (against the resident or worker, with a reason). Staff can also **cancel a job** (reason required, notifies both parties) but that is a separate audited admin RPC (`admin_cancel_job`), not a report outcome, though it can reference the report. No refunds: payments are cash and off-platform, so staff only mediate. Suspension timing (temporary or permanent) is a staff policy detail; schema stores `suspended_at`, `suspended_until` (nullable) and reason. All built in the admin phase; mobile apps only see the effects (suspended users are blocked by RLS).

15. **Stuck jobs (decided 26 to 27 Oct, user):** a job is stuck when it stays in one stage longer than allowed with no progress. Scheduled: work not started 24 hours after `scheduled_start`. In progress: not completed 48 hours after `started_at` (the app has no separate progress updates, so the status change is the only progress signal). Completed: cash not recorded by both sides 48 hours after `completed_at`. Open jobs are never stuck (they simply expire after 24 hours). The proposed "accepted, awaiting scheduling, 48 hours" rule does not apply: accepting a quote goes straight to Scheduled with the visit window. Handling: an hourly pg_cron sweep sets `stuck_since` and `stuck_reason` on the job (the status does not change and nothing is cancelled), notifies both parties and staff, and staff investigate and resolve in the admin portal. Jobs already waiting on a response inside the allowed time are not flagged; resolved or progressed jobs clear the flag. The thresholds are settings (`stuck_*_hours`, `job_expiry_hours`), not code. An automated call stays later.

16. **Suspended worker with an active job (proposed default, 27 Oct, user):** suspending a worker immediately blocks new interest, quotes and jobs. Any active job (`scheduled` or `in_progress`) is flagged `under_review_reason = 'worker_suspended'` (status unchanged, nothing cancelled), the resident and staff are notified, and staff decide: resume, replace the worker, or cancel. History, quotes, photos and cash records are kept. Nobody is assumed to owe payment for unfinished work.
17. **Cancellation after acceptance (proposed default, 27 Oct, user; flow refined 27 Oct):** before acceptance the resident cancels directly (`cancel_job`). After acceptance, neither side can cancel unilaterally. Flow: the user opens an accepted, scheduled or in-progress job and taps **Request cancellation**, picks a reason (`schedule_conflict`, `no_longer_needed`, `price_dispute`, `safety_concern`, `worker_unavailable`, `other`) and may add details; `request_cancellation(job_id, reason_code, details)` creates a row in `cancellation_requests` (job, requester, requester_role, reason_code, details, status `pending`, decided_by, decided_at, decision_note). **The request is separate from the job's status:** the job keeps its status (scheduled or in_progress) and a derived flag `cancellation_pending` (exists a pending request) drives the banner "Cancellation requested, under review" in both apps. The other party and staff are notified. Staff decide (`admin_decide_cancellation`, admin phase): approved makes the job `cancelled` (reason, requester and decision recorded), declined leaves it active; both outcomes are written to `job_events` and `audit_log`. One pending request per job; the requester can withdraw it (`withdraw_cancellation_request`) before a decision. For jobs in progress the app must say clearly that the request does not stop the work or settle any payment dispute, and that staff will give instructions where safety is a concern (safety issues should use "I feel unsafe" and the report flow). Staff can also cancel directly (`admin_cancel_job`). Needs new screens in both apps: see UI-UX.md section 8.
18. **Reviews (proposed default, 27 Oct, user):** the resident can review within **7 days after the job is marked completed** (and after cash is collected); `review_window_days` is a setting. **Top rated** = at least **10 completed jobs** and an average of **4.5 or higher** from eligible reviews (`top_rated_min_jobs`, `top_rated_min_rating` settings); always show the review count next to the average. **Workers rating residents is NOT adopted for MVP 1:** it contradicts the earlier decision (resident to worker only, anonymous) and has no screens. Parked for MVP 2 and still to confirm with Shariq.
19. **Document retention: configurable, pending legal review (27 Oct, user).** No fixed period is committed. Retention periods are settings (`retention_*_months` in `app_settings`, unset by default so nothing is auto-deleted until policy is approved). Access to identity documents (CNIC, bill, police certificate) is restricted to the owner and staff. Earlier figures (5 years for job, quote, cash, report and audit records; 1 year for photos and evidence) are only placeholder suggestions for the legal review, not decisions. A documented deletion procedure and account-deletion handling (remove or anonymise where legally allowed, keep records that must be retained) are needed before launch.
20. **Commission: 0% in MVP 1 (decided 27 Oct).** No commission fields, deductions or payment processing. Quotes and cash records already store amounts, so a commission model can be added later by migration.
21. **Helpline 1092: unverified, hidden until DHA confirms (27 Oct, user).** The number must not be published as an official DHA Works helpline until DHA confirms it is correct and authorised for this purpose. `app_settings` holds `helpline_number` (empty until confirmed) and `helpline_enabled` (false). While disabled, the apps hide every Call helpline button and the FAQ lines that mention the number; Report a problem and I feel unsafe still work and alert staff in the portal. Once confirmed, suggested wording: "For assistance with DHA Works, contact the helpline at [number]. For emergencies or immediate danger, contact the appropriate emergency services." Do not promise an immediate response. Draft FAQ answers (need Shariq's approval): workers are reviewed and approved by DHA before they can accept jobs; the full address and phone number are revealed to the worker only after you accept their quote; payment is made directly to the worker in cash; if something goes wrong, report it in the app and DHA staff review it; after accepting a quote you can request cancellation but DHA staff may need to review it; both parties confirm payment in the app and mismatches go to staff.

## 10. Next steps

1. Shariq reviews this doc and answers section 9.
2. Update PRD, USER-FLOWS, ARCHITECTURE, DATA-MODEL, TESTING to match.
3. Write migrations in this order: extensions and enums; identity and verification; catalogue and settings; jobs, interests, quotes; cash, reviews, reports; notifications and audit; RLS; RPCs; seed; pgTAP tests. Review each before the next.

## 11. Changes from Shariq's feedback (27 Oct, applied 28 Oct, migration 0013)

- `jobs.material_bill_path`; `complete_job` requires it when the accepted quote has materials above 0.
- A cash difference no longer disputes the job or files a `cash_price` report; the job closes as `cash_collected`.
- `submit_review` with a mean score below 3 files a system-generated `poor_work` report.
- Drafts are not purged (section 7 updated).

### attach_material_bill (0045, 10 Nov; window narrowed by 0047, 11 Nov)

**11 Nov (user): the bill is attached only while the job is `in_progress`, i.e. between Start job and Mark complete, at any moment of that window. It is required when the accepted quote has materials above 0: `complete_job` refuses without it. Earlier statuses (quoted, scheduled) are refused.**

`attach_material_bill(p_job_id uuid, p_bill_path text)`: worker only. Files or replaces the bill photo (`job-media`, first folder = the worker's id, the file must exist) on the worker's own sent or accepted quote while the job is interested, quoted, scheduled or in progress and the quote has materials above 0. Records `bill_attached` (resident-visible). `complete_job(p_job_id, p_bill_path default null)` uses the attached bill when no path is given and files a given path on the quote too.

### Admin step-up (0048, 11 Nov)

`admin_verified_sessions.fresh_at` (set by every successful `admin_verify_code`), `private.admin_fresh(p_minutes default 15)`, `admin_step_up_status()` returning `fresh` / `needs_code` / `not_admin`. `admin_issue_challenge` now also serves an already verified session (same limits). `admin_verify_code` on success sets `fresh_at`, renews a verification whose 4 hours are over, and audits `admin_step_up` (already verified) or `admin_signed_in`. Guarded by the freshness check (raise `confirm with a new code`, P0001, after `is_admin()`): `invite_staff`, `revoke_staff_invite`, `admin_remove_staff`, `admin_set_account_status`, `admin_cancel_job`, `admin_decide_cancellation`, `admin_job_replace_worker`, `admin_save_settings`, `admin_add_category`, `admin_update_category`, `admin_set_phase_active`. Reads and low-risk actions (notes, review hide/show, report decisions, helpline log) stay on the plain verified session.

### Admin hardening (0046, 10 Nov)

A verified admin session lasts 4 hours (was 12): `is_admin()` requires `admin_verified_sessions.verified_at` within 4 hours. Wrong-code guesses are counted per **account**: after 10 wrong guesses in an hour the account is locked for the rest of that hour, however many codes it asks for; every wrong guess is audited. `check_staff_invite(email, token)` lets the portal check an invitation **before** it creates an account, so a stranger cannot fill the user list through the public invitation page. Step-up (0048) builds on this; see above.

### Report tracking and suspension notices (0053, 14 Nov 2026)

A report can be followed by the person who filed it, and DHA staff notices reach the people involved.

- **Reporter notices** are written by triggers on `reports` (`private.report_notices`), so every path behaves the same and each step is announced once (a repeat of the same step adds nothing; system-generated reports send none): `report_received` (filed), `report_in_review` (staff first open it), `report_resolved` with payload `outcome` = `action_taken` (warning or suspension) or `no_action`. The payload holds only `code` and `outcome`: no names, no punishment, no staff reason.
- **Account notices** are written by a trigger on `profiles.account_status` (`private.account_notices`), in the same transaction as the change (so they exist before access is blocked): `account_suspended` (payload `message` = the reason staff wrote, `until` = end date or null) and `account_reactivated` (`expired` = true when it ended by itself). The earlier direct notice in `admin_set_account_status` was removed so a reactivation is announced once.
- **Suspensions with an end date:** `admin_set_account_status(p_profile, p_suspend, p_reason, p_days default null)` (the 3-argument form was dropped; callers that pass three arguments still work). `p_days` is 1 to 365 and only for a suspension; empty means "until staff lift it". `private.lift_expired_suspensions()` runs every 10 minutes (pg_cron job `dw-lift-suspensions`), lifts suspensions whose `suspended_until` has passed, and audits it (actor null).
- **`my_reports(p_limit, p_offset)`**: the signed-in worker's or resident's own reports (not system ones), newest first, paged (limit 1 to 50). Row: `id, code, kind, status` (`submitted`, `under_review`, `resolved`), `outcome` (only when resolved), `job_title, job_code, details` (the reporter's own words), `created_at, updated_at, resolved_at`. Nothing about the other person or the staff decision. `reports.updated_at` (new) is kept by a trigger.
- **Privacy:** app users could read their own report rows with the staff-only columns. Table-wide SELECT was revoked from `authenticated`; only `id, code, job_id, kind, status, created_at, updated_at, resolved_at, reporter_id, reporter_role, reason_text, system_generated` are granted (RLS still limits rows to the reporter; staff use the admin RPCs). Tests that need `action`, `action_reason`, `against_id` or `assigned_to` read them as the database owner.
- `private.notify` no longer drops a `report_warning` that is tied to a job the worker's quote was rejected on.
- `admin_user_detail` also returns `suspended_until`.
- Push (Edge Function `send-push`, deploy needs approval): wording for all of these notices, for residents and workers (`templates.ts`). A push that fails is released for the 10-minute retry; the in-app notice is already saved.
- **Verification decisions tell the person why:** the `verification_decided` notice now carries `reason` (the text staff wrote, 3 to 500 characters) for `ask_for_changes`, `visit_hq` and `reject`; an approval carries only `decision`. `send-push` pushes it for residents and workers (title by decision, body = the reason, cut to 160 characters; a general sentence when there is none).

## Additions of 14 to 15 Nov (migrations 0053 to 0057)

| Item | What it is |
| --- | --- |
| `my_reports(p_limit, p_offset)` (0053) | The caller's own reports with a plain status (submitted, under review, resolved) and, for resolved ones, only "action taken" or "no action". |
| Staff notices (0053) | Notification types `report_received`, `report_in_review`, `report_resolved`, `report_warning`, `staff_message`, `account_suspended` (reason, end date), `account_reactivated`, and `verification_decided` now carries `payload.reason`. |
| `admin_reopen_rejected(p_profile, p_reason)` (0054) | Admin, fresh code. `rejected` to `needs_changes` with a note the applicant sees; audit `verification_reopened`. |
| `admin_verify_code(p_code)` (0055) | A correct emailed code marks the session verified and fresh again (audit `admin_signed_in` or `admin_step_up`). |
| `private.worker_has_job_in_progress(uuid)`, `private.lock_worker_jobs(uuid)` (0056, 0057) | Helpers; a per-worker advisory lock; executable by `authenticated` because views call them. |
| `quotes.busy_eta_minutes`, `quotes.busy_eta_pending` (0057) | Minutes the busy worker said the current job will take; true while the answer is owed. Constraints: 5 to 4320, and pending implies no minutes. Column SELECT granted to `authenticated`. |
| `accept_job(..., p_busy_eta_minutes default null)` (0057) | For a busy worker without a time the quote is held (`busy_eta_pending`), the worker gets `busy_eta_needed`, the customer is told nothing yet. With a time it behaves as before and stores it. A free worker's time is ignored. Refuses a second held quote ("tell the customer how long ... on your other quote first"). |
| `set_busy_eta(p_quote_id, p_minutes)` (0057) | The worker answers (5 to 4320); the quote is released and the customer gets `quote_received` with `busy_eta_minutes`. Refuses a late or repeated answer. |
| `resident_quotes.worker_phone` (0010, changed by 0118 on 16 Dec 2026) | The worker's phone for the customer: for an `accepted` quote, and since 0118 also for the live waiting quote (`sent` on a `quoted` job) so the customer can call about the price. Null for every other quote and on cancelled or expired jobs. Test: `worker_phone_at_quote.test.sql`. |
| `resident_quotes.busy_eta_minutes` (0057) | The estimate for the customer; quotes still waiting for it are not in the view, and `quotes_read` hides them from the job owner. |
| `accept_quote`, `reject_quote`, `revise_quote` (0057) | Refuse a quote that is still waiting for the estimate. |
| `start_job` (0057) | Refuses while another job of the worker is in progress. |
| `private.expire_busy_eta()` + cron `dw-busy-eta-expiry` (0057) | Withdraws held quotes older than 30 minutes, reopens the job, notifies the worker (`busy_eta_expired`). |
| `worker_feed` (0057) | Back to showing jobs to a busy worker (0056 had hidden them). |

## Admin password reset functions (20 Nov 2026, migrations 0068 and 0069)

All service-role only unless noted; no grants to anon or authenticated except the last one. `admin_reset_issue(p_email)` makes a 10-minute code (1 a minute, 5 an hour, stores sha256(code || id)). `admin_reset_confirm(p_email, p_code, p_password)` checks the code (5 tries, 10 wrong an hour lock), sets the password (12 to 72 bytes, bcrypt), deletes all sessions of the user, writes audit rows and a 10-minute marker in `admin_reset_signins`. `admin_verify_after_reset()` (authenticated, password session only) consumes the marker, marks the session verified and audits `admin_signed_in_after_reset`. `private.block_admin_password_change()` is a trigger on `auth.users`. `admin_issue_challenge` now needs a password session. Table `admin_reset_challenges` has RLS and no grants.


## 22 Nov 2026: migration 0071, DHA fee and dues (supersedes item 20 "Commission: 0% in MVP 1")

quotes.dha_fee (snapshot by trigger from app_settings dha_fee_percent / dha_fee_min), worker_dues and dues_payments (RLS on, no policy, no grant), private.dues_rows / dues_workers / dues_summary (allocation worked out on read), settle_cash creates the due when the job becomes cash_collected, get_my_earnings leaves the fee out, push preferences always push dues notices. Worker: my_dues(p_limit), submit_dues_payment(amount, method, reference); both also work for a suspended worker. Staff: admin_dues_counts, admin_dues_list, admin_dues_worker, admin_dues_payment_decide, admin_dues_record_payment, admin_dues_waive, admin_dues_warn, admin_dues_pay_to_save (all audited; the ones that change money check admin_fresh). Settings: rule group "dues" in private.rule_registry (admin_rules_save now accepts any group of the registry). Cron dw-dues-reminders (05:00 UTC). Notification types: dues_reminder, dues_payment_decided, dues_warning. Tests: supabase/tests/dues.test.sql. Reasons and rules: DECISIONS.md 22 Nov.


Migration 0072 (22 Nov 2026): hides the fee from customers: SELECT on quotes without dha_fee, the fee settings readable by staff and workers only (policy app_settings_read and get_setting), and my_job_fee(p_job_id) for the worker’s own fee.


Migration 0073 (22 Nov 2026): dues_payments.proof_path, bucket dues-proof (can_upload_dues_proof, own-folder upload, owner-or-staff read), more methods (sadapay, nayapay, other), submit_dues_payment(amount, method, reference, proof_path) replaces the three-argument version, admin_dues_list / admin_dues_worker return proof_path, my_dues returns has_proof.


Migration 0074 (22 Nov 2026): my_due_detail(p_due uuid), worker only (a suspended worker too): the due, its job (phase and lane only), the quote money (labour, materials, total, fee, earned, cash recorded) and the total owed; a due that is not the caller’s answers "this due was not found" like one that does not exist.


Migration 0075 (22 Nov 2026): closed table dues_pay_accounts (position 1 to 6, method, label, account_title, account_number); admin_dues_pay_accounts() (staff read) and admin_dues_pay_accounts_save(jsonb) (staff replace the list; is_admin, freshness, validation, audit row dues_pay_accounts_saved); my_dues() gains "pay_accounts".

Migration 0079 (22 Nov 2026): search_my_dues(p_query) searches all of a worker's dues and payments (word by word, plain text: job code, title, amount, state, date, transaction ID, way of paying; up to 50 of each); my_dues is rebuilt from the helpers private.due_items and private.payment_items. The short-lived "Clear all" (0077 hide, 0078 restore) is removed again: the two functions and the worker_hidden_at columns are dropped.

## 24 Nov 2026: migration 0080, automatic screenshot check of dues payments

`dues_payment_checks` (closed table: RLS on, no grant, not even for the service role) holds one row per checked payment: verdict (`matches`, `flagged`, `unreadable`), reason codes, the fixed fields that were read, the amount owed at the time, the picture's SHA-256 and the engine. `dues_check_context(payment)` and `dues_check_apply(payment, extracted, sha, engine)` are the only ways in and are granted to `service_role` only; `dues_check_apply` keeps only the known fields, applies the rules, writes an audit row (`dues_screenshot_checked`, actor null) and returns null for a payment that is no longer pending. `private.post_screenshot_check` (Vault names `reader_url`, `reader_secret`; never raises) is called by an after-insert trigger on `dues_payments` for pending payments with a screenshot, and by `private.retry_screenshot_checks` (cron `dw-dues-check-retry`, every 5 minutes, payments 2 minutes to 1 hour old with no check, 20 at a time). `admin_dues_list.pending_payments[]` and `admin_dues_worker.payments[]` gain `check` (null = not checked yet); `my_dues` and `search_my_dues` are unchanged. Helpers: `private.alnum_key`, `private.name_tokens`. The reason codes are listed in the migration header. Tests: `supabase/tests/dues_screenshot_check.test.sql`.

## Migration 0081: my_payment_detail(p_payment uuid) (26 Nov 2026)

One payment in full for the worker's payment detail screen. Worker only (a suspended worker too); a worker reads only their own payments, and a payment that is not theirs gives the same "this payment was not found" as one that does not exist. Returns `payment` (id, amount, method, reference, status, created_at, decided_at, reason, by_staff, proof_path: the worker's own screenshot path, needed for a short-lived link), `covers` (the dues it paid: due id, job id, code, title, phase, lane, completed_at, fee, covered, accrued_at, due_at, oldest first), `credit` (what stayed over after every due) and `projected` (true while the payment is pending).

**How "what it paid" is worked out.** Nothing is stored per due: confirmed payments are pooled and clear the oldest dues first (`private.dues_rows`). The function lays confirmed payments end to end in the order they were sent (created_at, id) and non-waived dues end to end oldest first (accrued_at, id); the overlap of a payment's stretch with a due's stretch is what it paid of that due; what lies beyond the last due is credit. A pending payment is a projection (laid after all confirmed ones and the pending ones sent before it); a rejected payment paid nothing. Because the list is always worked out from today's dues, waiving a due later can change it. The automatic screenshot check (0080) is never part of the answer. Test: `supabase/tests/dues_payment_detail.test.sql` (roles, other worker, exact overlaps, waived due excluded, rejected, projection, office cash with credit, sum equals what My Dues shows as paid).

**0081 applied on DEV on 26 Nov with the owner's OK**; migration list in sync; types regenerated from DEV are identical to the committed file; read-only check as the test worker matched the real history (Rs 160 paid DW-2095, DW-2094, DW-2783; rejected paid nothing; the pending Rs 50 would be all credit).

## Migration 0090: Ratings & Reviews for the worker, and voluntary account closure (1 Dec 2026)

**Privacy decision.** A worker may see the stars customers gave them, never the customers. `reviews` keeps its row-level security (resident and staff only) and its grants. The worker reads through `my_reviews(p_limit, p_offset)` (security definer, caller = the signed-in worker, no id parameter): a `summary` (count, average, behaviour, completeness, quality, hire_again_yes) and `rows` (opaque review id, month as the first day of the month, three stars, score, hire_again, broad trade). Never returned: comment, resident id, name, phone, plot or address, job id, code, title or exact date. Reviews staff hid (`hidden_at`) are excluded, so the summary matches `worker_details.rating_avg`. A comment can identify a customer, which is why comments stay out for now.

**Closure.** A worker asks DHA to close their account through the existing `worker_requests` table (new kind `deactivation`, new status `withdrawn`; no new table). A closed account is a suspended account with `profiles.closed_at` set, so every existing lock applies; `closed_at` tells a voluntary closure from a disciplinary suspension in both apps and the portal. A trigger clears it when the account is reactivated and writes an audit row. Nothing is deleted.

| Function | Who | What |
| --- | --- | --- |
| `my_reviews(integer, integer)` | worker | stars only, see above |
| `submit_deactivation_request(text)` | worker | one open request at a time, 3 per 30 days, reason 5 to 500 characters |
| `withdraw_deactivation_request()` | worker | marks the open request withdrawn (kept, audited) |
| `admin_deactivation_check(uuid)` | staff | active jobs, dues owed, payments waiting, open reports, blockers, `can_approve` |
| `admin_deactivation_decide(uuid, text, text)` | staff, fresh session | approve (refuses while a job is active, money is owed or a payment waits) or decline (reason needed); both audited and told to the worker |
| `admin_user_closure(uuid)` | staff | `closed_at` and the approved request for the person page |
| `my_requests`, `admin_requests_list`, `admin_requests_counts`, `admin_users_list` (replaced) | | know the new kind; the people list has a `closed` filter and `closed_at` |
| `private.closure_facts(uuid)`, `private.profiles_closure_reset()` | internal | no grant to any app role |

Active jobs = accepted by the worker and `scheduled`, `in_progress`, `completed` (cash not recorded) or `disputed`. Open reports are shown to staff and never block. EXECUTE is revoked from PUBLIC and anon on every new function. Audit actions: `closure_requested`, `closure_withdrawn`, `closure_approved`, `closure_declined`, `account_closure_reversed` (plus the existing `account_reactivated`).

## Migrations 0091 to 0093 (2 Dec 2026, all on DEV)

- **0091 `20261202090000_arrival_any_hour`:** `app_settings` `visit_first_hour` 8 -> 0 and `visit_last_hour` 21 -> 23 (only if still at the old defaults); `private.check_arrival_time(job, start)` checks the Karachi hour against those settings (the last hour counts in full, so up to 23:59), the customer's `preferred_date` and at least 30 minutes from now. A customer "ask for a window" must still end on the same day by `visit_last_hour:00`.
- **0092 `20261202100000_worker_switches_really_work`:** `private.apply_push_preferences()` (BEFORE INSERT on `notifications`) returns NULL for a worker's switched-off kind, so the row is not created: `new_job` when `notify_new_jobs` or `available_today` is off, `staff_message` (`notify_announcements`), `job_reminder` (`job_reminders`), `report_*` except `report_warning` (`notify_report_updates`), every other job notice (`notify_job_updates`). Never switchable for workers: verification_decided, account_suspended, account_reactivated, report_warning, busy_eta_needed, busy_eta_expired, dues_reminder, dues_payment_decided, dues_warning, time_change_requested. Residents unchanged (a switched-off kind only stamps `push_sent_at`). `public.worker_feed` shows nothing to a worker whose `available_today` is false.
- **0093 `20261202110000_bill_when_scheduled_and_customer_notice`:** `attach_material_bill(job, path)` accepts `scheduled` or `in_progress` (own accepted quote, materials above 0, bill under the worker's own folder) and notifies the customer with `bill_attached` (payload: title, replaced). The resident "Job updates" switch covers it. `complete_job` still needs a bill when materials are above 0.

## Migrations 0145 to 0147 (23 Dec 2026): worker app rules

**New refusals (the text the apps receive):**

| Function | Text | When |
| --- | --- | --- |
| `accept_job`, `submit_quote` | `you already have 5 quotes waiting for an answer` | the limit `worker_max_open_quotes` is reached |
| `accept_job`, `submit_quote`, `express_interest` | `this job is not available: you withdrew your quote on it` | the worker withdrew a quote on this job before |
| `accept_job` | `this job is not available: you already sent a quote on it` | a different quote on the same job; the **same** quote again returns its id |
| `start_job`, `complete_job`, `record_cash_worker` | `the customer asked to cancel this job: wait until DHA staff decide` | the customer's request is waiting |
| `file_report` | `attach at most 6 photos to one report` | |
| `register_device_token` | `invalid push token` | empty or too long |

**Sent twice:** the same report or support message within 10 minutes, and the same document file, return the first id.

**Who reads what:**
- `jobs`, `cancellation_requests` and `quotes` have column rights. **A new column of these tables needs its own `grant select (...)`** and a line in `privilege_guard.test.sql`.
- `job_events`: the other person on the job sees only the event types listed in the policy. A new event type stays hidden until it is added there. Never put the DHA fee into a job event.
- A setting that shows there is a DHA fee goes into `public.is_fee_setting()`; the table rule and `get_setting()` both use it.
- `worker_jobs.resident_phone`, `plot_no`, `floor` are empty when `worker_sees_contact()` says no.
- `job-media` files are checked by `can_read_job_media()`, which looks the file up by its path first.

**Private helpers:** `charge_missing_cash` (hourly), `cleanup_notifications` (daily, 02:50 Karachi), `check_new_quote`, `withdrew_quote`, `still_active_worker`, `settle_pending_cancellation`, `release_quotes_on_suspend` (trigger on `profiles`).

**Lock order:** the worker's lock, then the profile row, then the job row, then `dues:<worker>`. A new function takes them in this order.

## Migration 0149 (30 Dec 2026): audit fixes

- `post_job`: refuses a `preferred_date` before today (Karachi) and more than `post_job_daily_limit` (20; 0 = none) posts by one resident in 24 hours.
- `submit_review`: `review_window_days` counts from the later of `jobs.completed_at` and `cash_records.worker_recorded_at`.
- `admin_dues_record_payment`: refuses the same `office_cash` amount for the same worker on the same Karachi day when neither has a reference.
- `admin_verification_review_document`: new `p_seen` (`verified`, `invalid`, `needs_resubmission` or `none`); refused when the current result differs. Null (an older portal page) is not checked.
