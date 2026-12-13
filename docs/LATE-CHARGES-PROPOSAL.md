# Late payment charges on DHA dues: discovery and proposal

Status: **proposal for discussion with the mentor and Shariq Bhai. Nothing is built.** Written 13 Dec 2026 from the owner's brief
("the late charge is a penalty to make workers take deadlines seriously, not revenue"). No code, migration or app was changed.

---

## 0. Read this first: two conflicts with decisions already taken

1. **"No late fee or interest, ever" was decided on 13 Dec 2026 (this morning).** When migration 0117 (stronger overdue warnings)
   was built, the owner chose "reminders and warnings only". 0117's header says: *no extra money at any age: nothing here touches
   an amount (no late fee, no interest)*. A late charge **reverses** that decision. It is the owner's call, but it should be a
   conscious reversal, written into docs/DECISIONS.md, not a drift.
2. **There is no automatic suspension today.** The brief says "the existing policy includes automatic suspension after five days
   overdue". That is not true: suspension has been manual since 22 Nov (migration 0071), and 0117 kept it manual (day 5 only
   writes an audit row so staff can decide). A pasted policy claimed the 5-day auto-suspension once before and was corrected.

Neither conflict blocks the discussion, but both must be settled before anything is built.

---

## 1. Recommendation in one paragraph

Charge **one fixed late charge per overdue spell**, after a **2-day grace period**, announced in advance, never compounding, never
per invoice, never daily. Keep it in the ledger as **its own line**, separate from DHA fees, so the original dues are never
changed. Stop the clock while a payment the worker submitted in time is waiting for staff, so DHA's own delay never punishes a
worker. Waiving a late charge always needs a reason and is reported. Repeat offenders get stronger consequences (a bigger second
charge, then a staff review), but that ladder is MVP 2. The penalty must stay invisible to customers.

---

## 2. Challenge: is a money penalty the right tool?

A late charge is not free. Before agreeing to it, the mentor should weigh these points.

- **The worker is holding DHA's money, in cash.** The fee is inside the cash the customer paid. A late charge makes paying late
  more expensive, but it does not change what pushes workers to pay at all, which is **access to new jobs**.
- **A penalty can push workers off the platform.** After a quote is accepted, the worker and customer have each other's phone
  numbers. A worker who feels punished can take the next job by phone, and DHA loses the fee and the penalty. A penalty that feels
  unfair costs more than it collects.
- **The strongest lever already exists, and a softer one is missing.** Suspension works but is drastic. A middle step, **"you can
  finish your current jobs but cannot send new quotes until your overdue dues are paid"**, is cheaper to run than a charge,
  needs no ledger change and hits exactly what the worker cares about. It is worth putting next to the charge as an alternative or
  a companion (decision M3).
- **The amounts are small.** DHA fees are a share of the labour price (Rs 50 on the DEV test jobs). A penalty that is large
  compared with the fee feels like a fine; one that is tiny is ignored. The amount needs a cap (section 4).
- **Today's verification is manual.** Until P2M (automatic payment confirmation, planned after DHA onboarding) exists, staff
  check every screenshot by hand. Any penalty design must survive slow staff without punishing workers who paid on time.

**Verdict:** a late charge is defensible as a deterrent if it is **predictable, announced, one-off and fair about DHA's own
delays**. The softer "no new quotes while overdue" rule probably does more for collection, and the two work well together.

---

## 3. The charging models compared

| Model | How it works | Financial | Operational | Worker experience | Verdict |
|---|---|---|---|---|---|
| 1. Fixed charge | e.g. Rs 100 once overdue | Predictable, easy to report | One row, one rule | Easy to understand and to warn about | **Good base** |
| 2. Percentage | e.g. 10% of the overdue amount | Scales with the debt; tiny on small fees | Needs rounding and a minimum | Harder to explain ("10% of what?") | Too weak on small dues, needs a floor anyway |
| 3. Daily charge | e.g. Rs 20 per day late | Grows without limit; looks like interest | Cron every day, many rows or a running total, disputes about each day | Feels like debt growing, panic, pushes off-platform | **Avoid** (the brief also says avoid compounding) |
| 4. After a grace period | Any model, applied only after N days | Fewer charges on honest slips | One extra date to compute | Fair: a one-day slip is not punished | **Use with model 1** |
| 5. One-off per overdue invoice | One charge per late due | With 5 small dues late, 5 charges | Many rows | A busy worker is punished 5 times for one late payment | **Avoid**; charge per spell instead |

**Recommended: model 1 plus 4, per spell, with a cap.**

- **Per spell, not per invoice.** A spell starts when the worker first has an overdue amount and ends when the overdue amount is
  back to zero. One spell gets at most one charge, however many dues fall into it. This matches how 0117 already counts warnings
  (once per spell, keyed on the oldest overdue date).
- **Cap:** the charge is never more than the overdue amount it punishes (a Rs 50 overdue fee gets at most Rs 50). Mentor decides
  whether to keep the cap (M2).

---

## 4. Recommended policy and trigger

Illustrative numbers only; every number is a setting staff can change, and the feature ships **switched off** (amount 0), like the
DHA fee did.

| Day (Karachi calendar) | What happens |
|---|---|
| Job's cash recorded | A due is created, due date = **end of the Karachi day**, 5 days later (today it is the exact clock time; see section 8.2) |
| Day before the due date | Existing reminder, plus: "Pay by <date> to avoid a late charge of Rs 100." |
| Due date passes (overdue day 1) | Existing reminder now says: "Overdue. A late charge of Rs 100 will be added on <date> unless you pay before then." |
| Overdue day 3 (after a 2-day grace) | **One late charge** added at the 10:00 Karachi run, unless the overdue amount is paid **or covered by a payment the worker submitted before then** that is still waiting for staff. This replaces 0117's "stronger warning" message with "A late charge of Rs 100 was added". |
| Overdue day 5 | Unchanged from 0117: an audit row so staff decide about suspension (manual). Optional: the "no new quotes" rule starts here or on day 3 (M3). |

Rules that make it predictable:

- **Warn before charging.** A worker always gets at least two notices naming the amount and the date before any charge.
- **No compounding.** No charge on a charge, no daily growth, no interest.
- **One charge per spell.** A new due that becomes overdue during the same spell adds no second charge.
- **A late charge has its own due date** (e.g. 7 days) but **never triggers another late charge**, even if unpaid.
- **Repeat offenders (MVP 2):** the second spell in 90 days costs double; the third flags the worker for a staff review (with a
  suspension recommendation). This keeps the penalty meaningful without growing a single debt.

---

## 5. Every situation, and what should happen

| # | Situation | Expected behaviour |
|---|---|---|
| 1 | Due date passes | Overdue reminder with days overdue, the coming charge and its date. No charge yet. |
| 2 | Worker pays immediately after the due date (within the grace) | No charge. Spell ends when the payment is confirmed; the confirmation counts from the time the worker **submitted** it. |
| 3 | Worker does not pay for several days | One charge on overdue day 3. Day 5 audit row for staff (manual suspension). Daily reminders continue; no more charges in this spell. |
| 4 | Worker pays part of the overdue amount | Payments clear the oldest lines first (today's rule). If any overdue amount is still unpaid when the grace ends, the charge applies. Mentor may set a small threshold so a Rs 5 shortfall does not trigger it (M6). |
| 5 | Worker submits proof before the deadline, staff verify later | **The clock stops.** A pending payment that covers the overdue amount and was submitted before the charge time prevents the charge. If staff **confirm** it, no charge, ever. If staff **reject** it, see 6. Staff should verify within 24 hours (service level, M8). |
| 6 | Payment is rejected | The worker gets the reason (today's rule) and **24 hours** to pay again before a charge is added, if the grace has already ended. Repeated fake or wrong proofs are a conduct matter for staff, not a bigger charge. |
| 7 | Duplicate payments | The same transaction reference cannot be used twice (unique index today). A genuine second payment becomes **credit**, which pays the next dues and charges automatically. No refunds (existing rule). |
| 8 | Worker asks staff to waive the late charge | Staff can waive **the charge alone** (the fee stays), with a required reason, audited, shown in reports. Who may approve: M4. |
| 9 | Worker disputes the original due | Staff record the dispute (MVP 2: a "disputed" flag pauses the charge on that due). MVP: if staff uphold the dispute they waive the fee **and** the charge of that spell; if they reject it, both stand. |
| 10 | Worker becomes suspended | The charge stays. A suspended worker can still open My Dues and pay (today's rule). No new charges are added while suspended (the spell already has its one charge). |
| 11 | Worker pays everything after suspension | Spell ends. Reactivation stays **manual** today; staff see "all dues paid" on the worker's page. MVP 2 option: reactivate automatically when the suspension reason was unpaid dues (M7). |
| 12 | Several outstanding invoices | One spell, counted from the oldest overdue due (as 0117 does). One charge for the spell. |
| 13 | A charge was applied and another bill becomes overdue | Same spell: no new charge. If the worker had cleared all overdue amounts first (spell ended) and a new bill becomes overdue later, that is a **new spell**: new warnings, a new charge (and in MVP 2, the repeat-offender ladder). |
| 14 | Staff change the rule after charges exist | Each charge stores the rule it used (amount, grace, cap). Old charges never change. |
| 15 | The DHA fee is switched off (0%) | No new dues, so no new charges. Existing dues and charges stay payable. |
| 16 | Customer side | **The customer never sees fees or charges** (migration 0072 rule). Nothing changes in the customer app, so no pull request is needed. |

---

## 6. Worker app (My Dues)

Keep fees and charges visibly apart, and always show the total.

```
┌ My Dues ──────────────────────────────────────┐
│ Overdue for 4 days                    (red)   │
│ Pay Rs 350 to clear everything                │
│                                               │
│ DHA fees                                      │
│   DW-2861 · Plumbing   due 9 Dec   Rs 150     │
│   DW-2870 · Electrical due 12 Dec  Rs 100     │
│   Fees total                       Rs 250     │
│                                               │
│ Late charges                                  │
│   Late charge · added 12 Dec       Rs 100     │
│   (you were 3 days late paying the 9 Dec fee) │
│                                               │
│ Total to pay                       Rs 350     │
│ [ Pay now ]                                   │
│                                               │
│ Waiting for DHA to check: Rs 200 sent 13 Dec  │
└───────────────────────────────────────────────┘
```

- **The top line states the situation:** "Pay by 15 Dec" (amber), then "Overdue for N days", then "Late charge of Rs 100 added".
- **Before a charge:** a line in the banner: "A late charge of Rs 100 will be added on 12 Dec if not paid."
- **Each due card** shows its original due date and the days overdue; tapping it opens the job (already built, 0074).
- **The late charge card** says why it was added and when, and links to the fee it followed. It never shows as part of a fee.
- **Payment methods** are unchanged: JazzCash, Easypaisa, bank, SadaPay, NayaPay, Other (screenshot required), office cash by
  staff.
- **Verification status** per payment is unchanged: Waiting, Confirmed, Rejected with the reason and "Pay again".
- **Suspended screen:** add the total including charges and the line "Pay everything, then contact DHA to reactivate your account"
  (or "you will be reactivated automatically" if M7 says so).
- **Notices:** the reminder, "late charge coming", "late charge added", "late charge waived" (new types; `send-push` needs new
  wording and a redeploy).

---

## 7. Admin portal

- **Dues list, Overdue tab:** add columns "Days overdue" and "Late charge" (none / will be added on <date> / Rs 100 added
  <date> / waived). Sort by days overdue.
- **Worker's Dues tab:** fees and charges in separate tables; each charge shows the rule it used, when, and the spell it belongs
  to. Buttons: Waive charge (reason required), and the existing Waive due, Record office cash, Warn.
- **Payment check:** a pending payment shows "Submitted before the deadline, the charge is on hold" so staff know the order
  matters. Confirming it ends the hold without a charge.
- **Calculation is never done in the portal:** the database adds charges; the portal only shows them (same as fees today).
- **Waiver approval:** today every admin is equal (staff roles were deferred by the owner). Options: any admin with a reason
  (as fee waivers work today), or a second admin must approve waivers (MVP 2). Decision M4.
- **Audit:** every charge, waiver and rule change gets an audit row (actions `dues_late_charge_added`, `dues_late_charge_waived`,
  `dues_late_charge_held`, `dues_late_charge_released`), shown in Settings > Audit log, like 0117's rows.
- **Settings > Dues:** Late charge amount (0 = off), Grace days, Cap on/off, Rejection grace hours; later the repeat ladder.
- **Reports:** Dashboard "DHA fees" card gains a "Late charges" line (outstanding / collected / waived). Analytics > Money
  shows late charges as their **own figures**, never added into fees. The dues CSV export gains a "kind" column (fee / late
  charge).

---

## 8. Technical and financial impact (from the current code)

### 8.1 Ledger: what exists and what to add

- `worker_dues`: one row per job (`job_id` unique, not null), `amount`, `accrued_at`, `due_at`, waiver columns. Closed table (RLS on,
  no grant), reached only through functions.
- `dues_payments`: pending / confirmed / rejected, screenshot, unique reference per method, decided by staff.
- `private.dues_rows` **works out who paid what on read**: confirmed payments clear the oldest dues first; extra is credit.
  Nothing is stored per due, so no re-allocation is ever needed. This is a strong base: it makes the original amounts impossible to
  overwrite by design.

**Recommended addition:** a new closed table `worker_late_charges` (worker, amount, `spell_start` = the oldest overdue due date,
`charged_at`, own `due_at`, the overdue amount it was based on, a snapshot of the rule, waiver columns), with
`unique (worker_id, spell_start)` so the daily run can never charge the same spell twice. `private.dues_rows` returns charges as
extra lines with a `kind` column, so allocation stays in one place.

- **Allocation order:** oldest line first, as today. A charge is dated when it is added, so it sits after the fees it punishes and
  before newer fees. Mentor may prefer "fees before charges" (M5).
- **Not chosen:** reusing `worker_dues` with a `kind` column. Its `job_id` is not null and unique, and many functions read it
  assuming every line is a job; a separate table touches less.

### 8.2 Dates and time zone

- Today `due_at = moment the cash was recorded + 5 × 24 hours`, an exact time (e.g. 3:47 PM). For penalties the deadline must be
  something a worker can remember: **end of the Karachi day**. Change for new dues only; old dues keep their time.
- `overdue` is decided by `due_at < now()` in the database (good: one clock). The 10:00 Karachi cron (`dw-dues-reminders`)
  already exists; the charge step goes into the same run (one place, once a day, idempotent through the unique key).
- The open time-zone audit (13 Dec) found the worker app formats dates in the **device** zone. Before penalties go live, the dates
  on My Dues must be pinned to Karachi, or a worker abroad or with a wrong phone clock sees the wrong day.

### 8.3 Payment verification and holds

- Today a pending payment counts for nothing until confirmed. The charge step must treat "pending, submitted before the charge
  time, covering the overdue amount" as a **hold**: no charge; decided when staff confirm (no charge) or reject (24-hour grace,
  then charge).
- `admin_dues_payment_decide` can change the confirmed amount (when less arrived). If the corrected amount no longer covers the
  overdue amount, the hold is released and the charge follows the rejection rule.

### 8.4 Partial payments, credit, waivers

- Partial payments already work (oldest first). The charge simply looks at "overdue amount still unpaid" after the grace.
- Credit already exists and will pay charges automatically.
- `admin_dues_waive` waives a whole **fee** and cannot be undone. A new `admin_dues_waive_late_charge` is needed; it should not
  touch the fee.

### 8.5 Suspension and reactivation

- Suspension is manual (`admin_set_account_status`), optionally timed (`lift_expired_suspensions`, cron `dw-lift-suspensions`).
  Reactivation clears suspension flags on jobs (0104). Nothing reactivates on payment. Unchanged unless M7 says otherwise.

### 8.6 Permissions and privacy

- New functions follow the existing pattern: worker functions check the caller is that worker; staff functions need `is_admin()`,
  write an audit row and have pgTAP checks for anon, resident, worker and admin.
- **Customers can never read fees or charges** (0072); the new table gets no grant at all.

### 8.7 Tests that must exist before release

pgTAP on the hosted TEST project, through the real functions and as the app role (lesson of 0087):

- charge added exactly once on overdue day 3; never on day 1 or 2; never twice in a spell (run the sweep twice);
- a pending payment submitted before the deadline holds the charge; confirm = no charge; reject = charge after 24 hours;
- partial payment below the overdue amount still charged; full payment inside the grace = no charge;
- a charge never creates another charge; new spell after the overdue amount reached zero gets a new charge;
- waiving a charge leaves the fee; waiving a fee leaves the charge unless staff waive both; both audited;
- the fee and the original dues are unchanged after a charge (amounts, dates);
- suspended workers: no new charge, can still pay;
- customer, anon and worker-of-another-worker cannot read any charge;
- Karachi midnight boundaries (a due at 23:59 and 00:01).

Worker app unit tests for the My Dues view model (fees and charges apart, totals). Admin unit tests for the new columns.

---

## 9. Decisions for the mentor and Shariq Bhai

| # | Decision | Options | Suggested |
|---|---|---|---|
| M1 | Reverse the 13 Dec "no late fee, ever" decision? | Yes / no | The owner's call; record it either way |
| M2 | Charge amount and cap | Fixed Rs ___; cap at the overdue amount or not | Fixed, with the cap |
| M3 | Add "no new quotes while overdue" | No / from day 3 / from day 5 | From day 3, together with the charge |
| M4 | Who can waive a late charge | Any admin with a reason / a second admin approves / owner only | Any admin with a reason now, second approval in MVP 2 |
| M5 | What a payment clears first | Oldest line first / fees before charges | Oldest first (today's rule) |
| M6 | Threshold so small shortfalls do not trigger a charge | None / Rs ___ | A small threshold |
| M7 | Reactivate automatically when everything is paid | Stay manual / automatic if suspended for dues | Stay manual in MVP |
| M8 | How fast staff must check payments | 24 h / 48 h | 24 h (the hold protects workers either way) |
| M9 | Repeat-offender ladder | None / double second charge / staff review on the third | MVP 2 |
| M10 | Grace length | 1 / 2 / 3 days | 2 days |

---

## 10. MVP versus MVP 2

**MVP (if M1 is "yes")**

- One fixed charge per spell after the grace, with the cap; settings, switched off by default.
- Warnings naming the amount and date before the charge (extends 0117).
- The pending-payment hold and the 24-hour rejection grace.
- Separate ledger table; fees never changed; charges in My Dues and the admin Dues pages; waive charge with a reason; audit rows;
  late-charge lines in the dashboard card, Analytics and the CSV export.
- Due dates at the end of the Karachi day for new dues; Karachi-pinned dates on My Dues.
- pgTAP tests listed above.

**MVP 2**

- Repeat-offender ladder (bigger second charge, staff review on the third).
- Second-admin approval for waivers (needs staff roles).
- A "disputed" flag on a due that pauses its charge.
- Automatic reactivation after paying, if chosen.
- P2M automatic payment confirmation (removes most of the verification-delay problem).

**What it touches if built:** one migration (new table, `dues_rows`, the daily sweep, new staff functions, settings), `send-push`
wording and a redeploy, worker app My Dues and Suspended screens (needs a new EAS build; the free build quota is used up until
1 Jan 2027), admin portal Dues pages, dashboard, Analytics and Settings in both portal copies. The customer app is not touched.
