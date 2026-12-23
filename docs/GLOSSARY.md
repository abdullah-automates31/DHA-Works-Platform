# Glossary

> **Planning document from October 2026, kept as history (note of 23 Dec 2026).** What changed since then:
> - **One worker at a time, no competing quotes:** a worker takes a job and quotes it; the customer accepts, or asks for another worker and the job opens again.
> - **Time:** the customer picks the day, the worker proposes the arrival time, the customer may ask for another time. Nothing is moved after acceptance.
> - **Cash:** only the worker records it, once. The customer does not confirm an amount.
> - **DHA fee:** a share of the worker's labour price, owed by the worker to DHA (My Dues). Not planned in October.
> - **Customer app:** Shariq Bhai's own Kotlin app, not Expo. **Push:** Firebase (FCM), not Expo.
> - **Built although listed as later:** dashboard, analytics, helpline log, all-reviews screen, visit reminders.
>
> The current truth is [PROJECT-OVERVIEW.md](PROJECT-OVERVIEW.md); [DECISIONS.md](DECISIONS.md) wins every conflict.

| Term | Meaning |
| --- | --- |
| **DHA** | Defence Housing Authority, Karachi; the area DHA Works serves |
| **Phase** | A DHA subdivision, Phase 1 to 8; used to match workers to jobs |
| **Resident / customer** | A DHA resident using the DHA Works app; approved by staff before posting |
| **Approved / Verified** | A worker or resident approved by DHA staff after manual document review |
| **Pending review** | Applied and awaiting staff review; cannot post, quote or see jobs |
| **Needs changes** | Staff asked a resident to correct something and resubmit |
| **Visit HQ** | Staff decision asking a worker to come to the DHA office in person |
| **Suspended** | An account blocked after a report outcome |
| **Draft** | A job saved privately by the resident; not visible to workers |
| **Open** | A posted job visible to matching approved workers; lasts 24 hours |
| **Interested** | At least one worker has marked interest in an open job |
| **Quote** | A worker's itemised price: labour, materials, other, plus a visit window; final once sent |
| **Quoted** | At least one live quote exists on the job |
| **Accept** | The resident chooses one quote; it is atomic; the others become *not selected* |
| **Not selected** | A worker's quote that was not chosen |
| **Scheduled** | A quote was accepted; visit window agreed. The `accepted` status is unused for now. |
| **Expired** | An open job nobody accepted within 24 hours; the resident can repost |
| **Repost** | One-tap copy of an expired job into a new open job |
| **Completed** | The worker states the job is finished |
| **Cash collected** | Worker and resident recorded the same amount paid |
| **Disputed** | Cash amounts differ, or a report is open |
| **Reviewed** | The resident rated the worker (anonymous to the worker) |
| **Report** | A problem or "I feel unsafe" report; staff outcomes: no action, warning, suspend |
| **Helpline 1092** | The DHA staff helpline shown in both apps |
| **MVP 1 / MVP 2** | First release / next release (quote revisions) |
| **Admin / staff** | DHA team member using the web portal |
| **CNIC** | Computerised National Identity Card, the Pakistani national ID |
| **RLS** | Row Level Security: database rules limiting who can see or change each row |
| **RPC** | A SQL function the apps call to perform a checked action |
| **pgTAP** | Testing framework for Postgres |
| **pg_cron** | Postgres scheduler used for expiry and reminders |
| **Edge Function** | Server-side code on Supabase for things the database cannot do (push) |
| **EAS** | Expo Application Services; cloud builds for the mobile apps |
| **Expo Go** | App for running Expo projects on a phone during development |
| **Monorepo** | One repository holding all apps and shared packages |
| **Audit log** | Append-only record of important actions |

## Terms added since November (23 Dec 2026)

| Term | Meaning |
| --- | --- |
| **Claim-and-lock** | A worker who takes a job locks it: other workers no longer see it until the customer decides |
| **Replace worker** | The customer sends the worker away; the job opens again and that worker cannot take it again |
| **DHA fee / dues** | The share of the labour price a worker owes DHA after a job; the customer never sees it |
| **Waive** | Staff take away the unpaid part of a due; what was paid stays paid |
| **Credit** | Money a worker paid above what was owed; it pays the next due |
| **Overdue visit** | A scheduled job that was not started 2 hours after the agreed time |
| **Busy worker** | A worker with a job in progress; can be booked, cannot start a second job for another customer or day |
| **Quote pause** | No new quotes while dues are overdue; built, switched off |
| **Alert DHA only** | "I feel unsafe" sent without a phone call; staff do not phone the customer first |
| **Emailed code** | The six digits staff type after the password; needed again every 2 days |
| **Sign-in ticket** | Proof that a staff password sign-in came through the portal's bot check |
| **DEV / TEST** | The two hosted Supabase projects with fake data; no production project exists |
| **RPC** | A database function the apps call; every step of a job is one |
| **pgTAP** | The database tests |
