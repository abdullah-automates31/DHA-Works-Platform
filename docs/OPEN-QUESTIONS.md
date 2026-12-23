# Open Questions

Updated 30 Oct 2026 (worker phone/WhatsApp auth); product defaults section still from 27 Oct 2026. From that date the builder (Abdullah) decides the remaining product and technical defaults; Shariq Bhai's confirmation is no longer required unless a row below says so. Every decision is in [DECISIONS.md](DECISIONS.md) and [DB-API-DESIGN.md](DB-API-DESIGN.md) section 9.

## Still unresolved

| # | Question | Current stance |
| --- | --- | --- |
| 1 | Workers rating residents | Not in MVP 1 (resident to worker only, anonymous). Revisit in MVP 2. |
| 2 | Retention period for identity documents and other records | Configurable, none committed, pending legal review. Access restricted to owner and staff. |
| 3 | Privacy policy and terms | Needs legal review before public launch (identity documents, verification, disputes, liability, personal data). |
| 4 | Helpline 1092 | Reported to be the DHA security helpline (not verified by us). Hidden behind `helpline_enabled = false` until DHA approves presenting it as the DHA Works support line. Wording and FAQ answers also need approval. |
| 5 | Production WhatsApp OTP | Worker app now uses phone + WhatsApp OTP with local fixed test OTPs. Production still needs a Twilio or Twilio Verify account with a WhatsApp sender/Messaging Service, the server-side token, and cost confirmation. Email-only worker accounts need a one-time phone-link migration. |
| 6 | Store accounts | Provisional names DHA Works and DHA Works - Worker. Google Play account (one-time fee, account holder 18 or older); DHA should own the publisher account. Apple account later (no Mac available). |
| 7 | Real-data readiness | Own backup job and a tested restore before any real resident or worker data (see SECURITY.md). Free tier and fake data until then. |
| 8 | Existing email-only worker accounts | Auth users are linked by id; phone login looks up `auth.users.phone`. Existing email-only workers need a one-time staff/service-role phone link before they can sign in again. Path and approval flow not built. |
| 9 | Auth phone vs `profiles.phone` | W02 pre-fills the mobile from the profile or session but still allows edits, so the sign-in phone and contact phone can diverge. Decide whether to lock/change the auth phone with verification or keep them separate and document that login is by the original number. **Decided and built 6 Nov (migration 0033), at the user's request:** the contact phone of a phone account is the number that signed in (the client value is ignored). **Shariq, 6 Nov: no change-number feature**; the app offers no way to change the sign-in number. |
| 10 | Who may read worker files in `worker-media` | Policy `worker-media_read` lets every approved worker read other workers' profile photos and voice intros (the worker app does not use this). Residents cannot read them at all, so the customer app will need a policy if it shows the worker's photo or voice intro before or after a quote is accepted. Shariq to say what residents may see (5 Nov audit). **Default applied 6 Nov (migration 0032):** the files are readable only by the owner, staff and a resident who received a quote from that worker; other workers and users with no profile can no longer list or read them. Shariq to confirm, and to say whether a resident should see them before any quote. |
| 11 | Migration 0030 and the customer app | 0030 (pushed to DEV 5 Nov) stops a worker deleting a stored file that a job or quote names as its material bill, and `complete_job` checks the bill file exists. It changes no column the customer app reads. For information: once a bill is filed it stays; nothing to decide. |
| 12 | Before production (6 Nov audit) | (a) The fixed DEV test OTPs (dashboard test numbers) must be removed before real users; (b) set and check the hosted auth rate limits (SMS per hour, verification attempts) and enable a CAPTCHA or Twilio fraud guard, because sign-up is open to any phone number; (c) amount and text limits in 0032 are our choice (labour, materials and visit fee Rs 9,999,999; cash Rs 30,000,000; notes 300 to 1,100 characters): Shariq to confirm they fit real jobs; (d) `npm audit` run 6 Nov: 17 findings (2 high, 14 moderate, 1 low), all in build and development tooling; a bundle source-map check showed none of the vulnerable code is in the Android app (the only `@expo/cli` file shipped is a 1-file module loader), so they affect the developer PC, not users. `npm audit fix` (6 Nov) cleared the 2 high and 3 others by moving Expo packages to their latest SDK 58 patches (lockfile only; typecheck, lint, 226 tests, Android and iOS export all pass). 12 moderate remain (`glob`, `minimatch`, the typescript-eslint chain and `@expo/cli` through `expo`); npm's only fix is `--force`, which would downgrade Expo to SDK 52, so do NOT use it; wait for the next Expo SDK 58 patch and re-run. Separately, `npx expo install --check` lists 6 packages one patch behind the SDK (expo 58.0.21 vs 58.0.23, expo-audio, expo-linking, expo-router, expo-splash-screen, react-native-safe-area-context): update them with `npx expo install --fix` and re-test on a phone before the first release build. The `send-push` function was reviewed 6 Nov: shared-secret gate, constant-time compare, fails closed, 23 tests pass); (e) hosted DEV: set the tightened rate limits by hand in the dashboard (sign-ins 10 and verifications 10 per 5 min per IP, one SMS per number per 60 s); do not use `supabase:config-push -- dev --run`, because `config.toml` has Twilio disabled and no test numbers and the push could switch off phone sign-in and clear the dashboard test OTPs (checked 6 Nov: the guard passes, nothing was pushed); production gets them through the guarded push once Twilio is configured; (f) set the SMS OTP expiry (60 s) in the dashboard; (g) switch to Twilio Verify so a code dies after 5 wrong tries (GoTrue cannot), and turn on CAPTCHA or Fraud Guard because the 30 SMS per hour limit is project-wide. |

## Design work still to do

- New screens: Request cancellation (C22 resident, W18 worker) and the "cancellation requested, under review" banner.
- Screen corrections listed in [UI-UX.md](UI-UX.md) section 8: remove "Call, then quote" and the km filter, fix categories and multi-select, reword the reject-quote copy, add expired and Repost, add cash "waiting for confirmation" and "disputed" states, hide helpline buttons until enabled.
- Shariq cannot yet edit or comment on the design artifacts (the owner must re-invite him as Editor).
- Sign-in code screen (worker, built 29 Oct; phone/WhatsApp update 30 Oct): the designs show only W01 (email). The worker app now asks for a phone number and then a 6-digit WhatsApp code; the code step uses the W01 frame and controls, wording is ours. A matching design is needed (customer app too). Also confirm the production WhatsApp sender branding and message wording.
- Worker About you (W02, built 29 Oct), assumptions to confirm: (1) phone stored as +92 and 10 digits (3XX XXXXXXX); (2) **minimum age**: none enforced, only a real past date from 1900; Shariq to confirm the policy; (3) gender is required and limited to Male or Female as designed (the database also allows "other"); (4) all five fields are required before moving on. Design gaps: no back target on step 1 (the button is hidden there), no sign-out control (a small "Not you? Sign out" link was added), no Review step 4 screen.
- Temporary screens with our own wording until designed: "Documents come next" (W03), "You are approved" (W05), under review, Visit HQ, rejected, suspended, and "This is not a worker account" (a customer or staff phone number used in the worker app). W04 exists in the designs for pending but is not built yet. Confirm what Visit HQ and rejected should show, and whether a suspended worker should see a reason.
- Backend proposal (not applied): lock name, gender, date of birth and CNIC while an application is pending, visit_hq or rejected, not only after approval; see supabase/proposals/.
- Worker documents (W03, built 29 Oct), design gaps filled with our own UI, to confirm: (1) a small menu "Take photo / Choose from library" (and "Choose a PDF" for the certificate); (2) the 2 references form (name, mobile, address for each; set_my_references) behind a text link "Add 2 references instead", since the design only mentions the option; (3) the profile picture shows initials until a photo exists and the button reads "Add" then "Change"; (4) "Next: your work" checks the same requirements as submit_for_review and lists what is missing. Files: images are resized to 1600 px and saved as JPEG (quality 0.7, location data dropped), PDFs only for the certificate, 5 MB limit.
- Identity files cannot be replaced or deleted by the worker today (storage rules, 0012): each replacement leaves an orphaned CNIC or certificate image in the private bucket. Proposal supabase/proposals/20261029000019_identity_owner_delete.sql lets the owner delete (and, as Postgres requires, read) their own identity files while the application is editable. Needs a privacy decision; files already orphaned and unreferenced files need a separate clean-up.
- Worker Your work (W03b) and Under review (W04), built 29 Oct, assumptions to confirm: (1) trades come from the database (8 categories with their database names), not the 5 pills in the design; (2) experience (0 to 70 years) and visit fee (whole rupees, up to 7 digits) are optional, a blank fee stays 0 = no visit fee; (3) the voice card is designed only for the recording state, we added idle (microphone button) and saved (play, record again) states, a recording stops at 30 s and under 1 s is discarded, no minimum length is enforced although a schema comment says "14 to 30 s"; (4) the W04 helpline card is shown only when app_settings.helpline_enabled is true and a number is set (off until DHA approves); (5) the "Sign out" link on the under-review screen is ours.
- Backend gap found while testing W03b (not changed): set_my_categories and update_worker_details have no status check, so a worker whose application is pending, visit_hq or rejected can still change trades, experience, fee and the voice introduction that staff are reviewing. Same class as the identity-lock proposal; decide whether to extend supabase/proposals/20261029000018 to these. After approval, editing trades from the profile may be intended.
- Worker Areas (W05) and Home (W06), built 29 Oct, differences from the mock to confirm: (1) the tab bar has 4 tabs (Home, Open jobs, My jobs, Profile): the Requests tab is gone with direct requests; (2) a resident name appears on a job card only after that worker's quote was accepted (shortened, "Hira F."), otherwise only "Phase 6, Lane 7"; "Call, then quote" is removed; (3) "Today" lists jobs scheduled today or in progress that this worker won, not interested or quoted jobs (they belong in My jobs); (4) the 9-segment progress bar on a job card is not built because what each segment means is not defined; (5) job cards are not tappable until the job status screen (W12) exists; (6) the banner reads "N new jobs near you" for jobs in the worker's trades and phases (no distance); (7) the bell shows its dot when there are unread notifications and opens a placeholder; (8) an empty-day message ("No jobs scheduled for today.") is ours; (9) areas can be changed later from a "Change my areas" button on the placeholder Profile tab.
- Worker Open jobs (W07), built 29 Oct, differences from the mock to confirm: (1) the "Newest / Nearest" switch, the "Within 3 km" distance sheet and the km labels are not built (distance is out of the MVP, docs/UI-UX.md section 8); the order is fixed: ASAP jobs first, then newest first (FEATURES: "newest and urgent first"); (2) the subtitle lists the worker's own trades and phases ("Plumbing jobs in Phase 5, 6 and 7"); (3) the red Urgent chip and "As soon as possible" pill mark ASAP jobs, every other job shows an "Open" chip and its date and time window; "today" is added when an ASAP job was posted today; (4) the small squares are the first two real job photos (signed thumbnails), a "Voice note" chip shows when the job has one, nothing else is shown about the resident; (5) category icons for categories other than plumbing are our own simple drawings; (6) empty ("No open jobs right now") and error (with Retry) states are our wording, pull down refreshes and the list reloads when the tab is shown; (7) the arrow opens a temporary job screen until W08 exists; (8) the feed shows at most 50 jobs, no paging yet.
- Worker Job detail (W08), built 29 Oct, differences from the mock to confirm: (1) the resident card reads "Verified resident / Phase 6" with a person icon and no name or initials, as decided (the mock shows "Hira F." and "HF"); (2) the banner text "Call fast and send a clear quote to get chosen" is reworded to "Send a clear quote to get chosen." because calling before acceptance is removed, and it adds how many of the interested workers already sent a quote (quote_count, migration 0017); the banner is hidden when nobody else is interested; (3) the gold "New" chip has no defined rule: we show Urgent (ASAP), New (posted within 2 hours) or Open; (4) photos are shown in one row of up to three tiles, and scroll sideways when there are more (up to six), without a full-screen viewer; (5) the voice message plays from a signed link with a progress bar and its duration; (6) "I will quote this job" records interest (safe to repeat) and opens a temporary screen until the quote form (W10) exists; for a job the worker already engaged with the button reads "Create your quote", after a sent quote "Quote sent" (disabled), and for a job taken by someone else or no longer open the screen says it is closed to the worker; (7) a job that is gone, expired, in another trade or taken shows "This job is no longer available".
- Backend gap found while building W08 (not changed): express_interest checks the job status but not the 24 hour window, so until the hourly sweep marks a job expired a worker who reaches it by id can still register interest. The feed already hides expired jobs. Suggested fix: add the same expiry test to express_interest and record_job_view in a new migration.
- Worker Create quote (W10), built 29 Oct (**superseded 3 Nov**: the quote has no visit days or windows, no "Other" line and no bill; see the 3 Nov section below), differences from the mock to confirm: (1) the line "Agree the price over a call or after a site visit first" is removed, there is no contact before a quote is accepted (UI-UX section 8); the note reads "A sent quote cannot be edited."; (2) the materials list is optional (Shariq, 27 Oct) and has an "Optional" hint; (3) the preview shows Labour always and the Materials and Other lines only when they are above zero, the total is a preview and the database computes the real one; (4) visit days are today plus four days, visit windows are the five 2-hour windows of the design in the phone's local time, and a window that has already started is greyed out; (5) after sending, the worker returns to the job, which then shows "Quote sent"; the status screen of the mock (W12) is not built yet; (6) amounts are whole rupees up to seven digits (our sanity limit), no minimum price and no field for the optional free-text note of the quote.
- W09 (Direct requests) was not built: direct booking is out of the MVP (docs/DECISIONS.md, UI-UX section 8).
- Backend gaps found while building W10 (not changed): (a) quotes_other_note_required only checks that the note is not empty, so a note made of spaces is accepted by the database (the app trims and requires real text); suggested fix: compare against trim(). (b) As noted for W08, express_interest accepts an expired but not yet swept job; submit_quote does check expiry, so such a worker is stopped at the quote step with an "expired" message.
- Worker My jobs (W11) and Job status (W12), built 30 Oct, differences from the mock to confirm: (1) three tabs, Active / Completed / All: a completed job stays under Active until its cash is recorded (as drawn), jobs lost to another worker, cancelled or expired appear only under All; (2) a job lost to another worker shows a grey "Rejected" chip (was "Not chosen" until 3 Nov, and since 3 Nov the card cannot be opened); (3) the 9-segment progress bar uses interested 3, quoted 4, scheduled 5, in progress 6, completed 7, cash collected 8, reviewed 9 (3, 5, 6, 7 are from the mock, the others continue the pattern); (4) the Call button shows only on a job the worker won, never before acceptance; (5) "Report a problem" and "I feel unsafe" appear from the moment the job starts; (6) Start job and Mark complete ask for confirmation; a job whose accepted quote had materials needs a photo of the bill (uploaded to the private job-media bucket) before it can be completed; (7) empty and error states are our wording.
- Worker Record cash (W13), built 30 Oct, to confirm: (1) the red warning "Asking for more than the quote can get you suspended" is design copy, not a documented rule, kept as drawn; (2) the four reasons are stored as plain text in worker_reason; a "different" amount that equals the quote needs no reason; zero is allowed; (3) ~~both sides enter an amount~~ resolved 9 Nov: cash is worker-only, the worker's entry closes the job as cash_collected; (4) the mock says the customer must approve a different amount, but the database never blocks on a difference: it closes as cash_collected with matched = false for staff.
- Worker Request cancellation (W18), built 30 Oct: there is no design (docs say "to design"). We built a minimal screen in the same style: a note that the request does not stop the job, five reasons (schedule conflict, price disagreement, safety concern, I am not available, something else; "no longer needed" is the customer's reason), optional details up to 500 characters, and on W12 a "Cancellation requested" banner with Withdraw while the request is pending. Allowed only while the job is scheduled or in progress. Needs a design and the staff decision flow in the admin portal.
- Worker Report a problem (W14), built 30 Oct, to confirm: (1) the five reasons of the design map to report kinds: Customer rude = rude_damage, I felt unsafe = unsafe, Not at home = no_show, Refused to pay = cash_price, Other = other (poor_work is not offered to workers); (2) the stored text starts with the chosen reason ("Refused to pay: ...") because the database keeps the raw choice in reason_text; (3) "Other" needs at least 5 characters, the other reasons need no text; (4) up to 3 photos (the design shows one), JPEG/PNG/WebP up to 5 MB, uploaded to report-media under the worker's folder before the report is filed; the bucket has no owner delete rule, so a photo uploaded before a later failure stays unreferenced; (5) reports are offered from the moment the job starts, although the database also accepts them on a scheduled job; (6) the red helpline strip shows only when DHA enables the helpline; (7) "I feel unsafe" on W12 opens the same screen with that reason chosen.
- Worker Help and support (W17), built 30 Oct, to confirm: (1) the helpline card and the four FAQ answers are hidden until helpline_enabled is true (decided 27 Oct); (2) the FAQ wording is ours, adapted to the competition model: the old "Can I leave a job after claiming? Call the customer first" is now "Can I cancel a job after my quote is accepted?" and points to Request cancellation; the answer about suspension for asking for more than the quote is copied from the design and is not a documented rule; (3) "Email DHA support" is not built: there is no support address in app_settings; (4) the "Report a problem" row opens My jobs, because reports are filed per job.
- Worker Notifications (W15), built 30 Oct, to confirm: (1) the "New booking request" type of the mock is gone with direct requests; "Your rating was updated" is not built because the database sends no notification when a worker is rated (the rating shows on Profile); (2) the wording of each type (quote accepted, not selected, declined, job cancelled, expired, cash confirmed, cash amounts differ, job needs an update, cancellation requested) is ours: notifications carry only a type, the job title and sometimes a visit time, so the mock's "Hira accepted your quote of Rs 3,200" cannot be shown without exposing the resident's name; (3) the "3 new jobs in Phase 6" type is not built (no such notification exists); (4) tapping a row marks it read and opens the job status; (5) the bell dot clears when everything is read.
- Worker Profile (W16), built 30 Oct, to confirm: (1) "Cash this week" and "Rating" and "Jobs done" come from get_my_earnings; cash counts only jobs whose worker and customer amounts matched (mismatched jobs are left out until staff decide), and the week starts when the database says (date_trunc week); (2) the Category row opens a sheet that saves the worker's trades (several allowed, at least one); My areas opens the existing areas screen; (3) the mock's visit fee, language and reviews sheets are not in the approved rows and are not built; (4) a worker whose application is not approved can still change trades (backend gap recorded above, proposal 0018 does not cover it yet); (5) Sign out is on this screen.
- Live updates (Realtime), built 30 Oct: migration 0020 adds only public.notifications to the Realtime publication (each user receives only their own rows). Job lists, job status, Home and Profile refresh when a notification for that worker arrives (a notification is written in the same transaction as the change it announces); pull to refresh and refresh on screen focus remain as the fallback. Job tables are not published because workers and residents see different slices through views. Pushed to hosted DEV (0016, 0017 and 0020 on 31 Oct).
- The MVP Plan Google Doc is out of date.

## Technical setup (before M0)

- Node.js 22 and the Supabase CLI are installed. **Docker Desktop is installed but not running**; start it before `supabase start`. `pnpm` is not installed yet (needed when the monorepo is created).
- Create the local `supabase/` folder and a separate hosted development project (test data only; nothing deployed until the design is reviewed).
- Expo Go for early UI testing on an Android phone (an iPhone also works for early tests); a development build later if native features need it.
- Custom SMTP for auth email (Resend or similar) only if resident/admin apps use email sign-in; the worker app no longer sends auth email. Production worker auth needs Twilio/Twilio Verify WhatsApp instead.
- Stuck-job and other thresholds are settings, not code.

## Decided, kept here for reference

Competing quotes model, 24-hour expiry with repost, accept goes straight to Scheduled, no re-quote after a rejected quote, contact details only after acceptance, several categories per worker (eight total), voice notes in MVP 1, no distance filter, no chat, draft jobs, cash rules, report window and outcomes, cancellation requests after acceptance, stuck-job flags, quote revisions in MVP 2, commission 0%, own backups. Details: [DECISIONS.md](DECISIONS.md).

## From Shariq's 27 Oct feedback (assumed in migration 0013, to confirm)

- Answered 3 Nov (Shariq): the bill is required only when the quote has materials above 0, and it is uploaded at Complete Job (0026).
- Pending: "rated below 3" is built as the mean of the three scores being below 3.
- Pending: with a price difference the job closes as `cash_collected` and both amounts are kept for staff. Built that way.
- Pending: "v2 need expiry" is not understood (quote expiry?). Nothing built.
- UI only, no backend change: customer status-variation screen; C13 shows cash collected by the worker with a single "Review pending" view; remove W11 action buttons; remove the Direct requests screen.

## From the 1 Nov design update (v74)

- Pending: can a worker call the customer before the quote is accepted? Design and app now say no (no Call button, no name, no lane before acceptance; Call only on Scheduled and In progress).
- Built (UI only): W08b Job details opens from the "Job details >" link on W12 (route `job/[id]?from=status`; bottom bar "Back to job status" plus "Create quote" while the worker can still quote). The Requests tab and W09 were already gone.
- **Pending (conflicting answers from Shariq, 1 Nov): who picks the worker.** First reply: keep the current model (workers quote, the customer accepts one; "In discussion" is his label for `accepted`). Later message: "when the job is open, any worker can accept it. Once accepted, the job is locked with that worker. The customer can cancel the job or Replace worker; Replace worker asks for a reason and sends the job back to Open." Nothing is built for the second version. If it is chosen it brings back claim-lock and needs: a worker accept RPC, a customer replace-worker RPC with a reason (job back to `open`, previous worker excluded or not?), what happens to quotes (does the worker still quote after claiming, and does the customer then accept the quote?), notifications for the replaced worker, a rule on how many times a job can be replaced, updates to the status enum use (`accepted`), pgTAP tests, worker W08/W12 and customer screens, and the docs. Update 1 Nov: the user confirmed the claim-and-lock model is final, and the customer does not compare quotes. **Built 6 Nov (migration 0031, `accept_job`).** Two points were not answered, so defaults were used; Shariq to confirm: (1) **price:** the worker still states a price (labour and materials) when accepting, which becomes `agreed_amount`; the alternative is a fixed or customer-set price. (2) **customer approval:** ~~there is none before the worker comes; the customer's only remedy is Replace worker after the worker accepted.~~ **Answered by Shariq, 9 Nov: the customer must accept the price.** Built in migration 0043: the claim makes the job `quoted` (locked to that worker), the customer accepts (scheduled), replaces the worker (`reject_quote`, job back to open) or cancels. The old worker is told "You are no longer on this job. Do not travel to the customer's address." with no reason. **Customer app (Shariq), not built here:** show the accepted worker and price on a Scheduled job (no more compare-quotes screen), offer Replace worker, handle the new `job_accepted` notification, and stop using `accept_quote`/`express_interest`/`submit_quote` (they remain in the database until then; once the customer app has moved they can be revoked from workers).
- Built: Help and support "Report a problem" now opens a "Which job is this about?" picker (`report`), then the existing per-job report form. Reports are still per job; a general report with no job would need a backend change (file_report takes a job id), so it is not built. Ask Shariq if staff want reports without a job.

## Worker-app improvement document (3 Nov) and Shariq's confirmed answers (3 Nov)

Built in the worker app and the shared database (migrations 0024 to 0026): the materials toggle with an itemised list and an automatic estimated material cost; "Other" removed from the quote form; "Not chosen" is now "Rejected"; the customer chooses the schedule and the worker cannot; the status timeline turns "Completed" green with a tick; rejected and cancelled jobs are hidden from workers in the database. Shariq's answers:

1. **ASAP scheduling: decided.** The customer app must require a date and time for every job, including ASAP. The customer's schedule is the single source of truth. **Customer app (Shariq), not built here.** The database does not enforce it yet (changing `post_job` would break the customer app until it asks for a date); until the customer app does, an ASAP job is scheduled with no time and the worker is told to call the customer.
2. **Other: decided.** Only the quote's "Other (Rs)" line is removed. Keep the report reason "Something else", the `other` report kind and the columns `other_amount` and `other_note`.
3. **Cancellation notification: built.** It reads "This job has been cancelled. Do not travel to the customer's address." and opens nothing. A cancelled job stays invisible and inaccessible to workers (also to the worker who had accepted it).
4. **Lost jobs: confirmed.** A worker who loses a job (rejected, or the customer chose someone else while the job is closed) sees a bare "Rejected" card and cannot open or quote on it. A replaced or rejected worker stays excluded if the job reopens (Shariq confirmed 3 Nov: "No he cannot quote again. The rejected job will appear as rejected only. No status will be shown." Already built: the quote becomes `rejected`, the job is hidden and shows as one bare "Rejected" card). Also confirmed by Shariq (4 Nov): a worker who lost because the job went to another worker cannot quote again either. Both cases stay excluded, which is how the database already works (no change needed).
5. **Material bill: decided, built (0026).** A quote carries the itemised materials list and the estimated material cost, no bill. The actual bill is uploaded when the job is completed, and only when the quote has materials above 0 (older quotes too). `quotes.material_bill_path` and `resident_quotes.material_bill_path` stay in the database, unused, so nothing reading them breaks.
6. **Customer app (Shariq), not built here:** show "Rejected" instead of "Not Chosen"; stop showing the quote's visit window (new quotes have none: `resident_quotes.visit_start` and `visit_end` are null); keep showing the customer's own job schedule.
7. **Schedule restrictions: built.** Workers cannot change the schedule in the app or the API (no write access to `jobs`; `submit_quote` ignores any visit time). The Scheduled screen tells a late worker to call the customer.

## Admin portal (7 Nov 2026, docs/ADMIN-PORTAL.md)

1. **Email provider for the admin code (needed before the portal can be used on DEV).** The `admin-2fa` function sends the code through a mail API (Brevo is wired (supabase/functions/admin-2fa/mail.ts, v3 transactional API); another provider means changing that one file). Needs: a Brevo account, a sender verified in Brevo (a verified domain with SPF and DKIM is better for deliverability), a v3 API key as `ADMIN_MAIL_API_KEY` and the sender as `ADMIN_MAIL_FROM` (function secrets). Supabase's built-in email (2 per hour) cannot carry it.
2. **Authenticator-app 2FA (TOTP): DONE 14 Nov (migration 0052, on DEV).** It was never a paid-plan feature (corrected 14 Nov; only the phone factor is a paid add-on, see supabase.com/docs/guides/auth/auth-mfa/totp). Staff sign in with password + authenticator code; the emailed code only proves the mailbox when an authenticator is set up or replaced (first sign-in, "I lost my phone"). Still to do by the owner: confirm TOTP is on in the hosted DEV and PROD dashboards (it is on by default) and walk the first enrolment on the deployed site; decide who can recover an admin who lost both phone and mailbox (today: another admin removes and re-invites them).
3. **First admin account on hosted DEV.** Nothing creates the first admin; it must be inserted by SQL by the user (email + password in Authentication > Users, then a `profiles` row with `role = 'admin'`). Shariq's account is the likely first one.
4. **Content-Security-Policy still allows inline scripts** (Next.js bootstrap). A nonce-based policy is a later hardening step.
5. **Helpline log (screen A09):** the design shows a log of helpline calls, but nothing in the database records them (`report_calls` is per report). Where are helpline calls recorded, and by whom? Not built until answered.
6. **Dashboard numbers (A02) and the queue stats cards:** which figures does staff want (approved this week, average review time, ...)? Built in phase 3 from the audit log and decisions tables.
7. **Resident review has no field for the address printed on the utility bill:** staff compare it by eye with the address the resident gave (as in the design). Confirm that is enough.

### Admin portal phases 2 and 3 (8 Nov 2026): decisions made so the screens could be built, to confirm with Shariq

8. **Helpline log (A09) is built** as a staff-only table `helpline_calls` (caller name and phone, who, reason, outcome, notes, optional case number). It stores a caller's name and phone number: how long may it be kept? The design's "Open a new case from this call" is **not built**: a report needs a job and two accounts, which a phone caller may not have. Staff link a call to an existing case number instead.
9. **Report outcomes:** keep open (marks in review), warning (a message to the person reported, the staff reason is the text), suspend, close with no action. A resolved case cannot be reopened. Does staff want "reopen"?
10. **Staff cancel** works for jobs from open to disputed; a paid job (cash collected, reviewed) can never be cancelled. Both people are told; the reason stays on the job and in the audit log (the worker app may show it). Approving a cancellation request cancels the job; declining needs a note the requester sees.
11. **Under review flag:** staff can resume a job only when its worker is active; otherwise replace the worker (scheduled jobs only, same rule as the resident's replace) or cancel.
12. **Reviews:** staff hide a review instead of deleting it; a hidden review does not count in the worker's average and can be shown again. Which reviews should be hidden (abuse only? false claims?) is a policy question.
13. **Settings:** helpline number and show/hide, report window and review window (1 to 30 days), categories (add, rename, switch off; never delete; at least one stays on), phases (switch on or off; at least one stays on). Switching a category off does not remove it from workers who already have it.
14. **Staff invites:** the invite link (with a one-time token) is shown once to the inviter on screen and must be sent to the new person by the inviter; nothing is emailed. The new person creates their own password at /accept-invite (12 characters or more). If someone invites an email that already has an account, sign-up fails. Removing an admin suspends the account (no reactivation screen yet).
15. **Customer-app notice types to build (Shariq):** `worker_replaced_by_staff` (resident), `job_cancelled` and `cancellation_declined` (requester), `report_warning` and `staff_message` (both). The worker app already shows warning, message and declined.
16. **Staff messages** go out as notifications (3 to 300 characters) to active people only.
17. **Customer app Home: area (location pin) button hidden (8 Nov).** The pin next to the bell had no screen (App.kt wired it to nothing). It is hidden behind `AREA_PICKER_BUILT = false` in the customer app `HomeScreen.kt`. Shariq to design and say what it does. Proposal: a bottom sheet of DHA phases 1 to 8 that changes the default address phase (`addresses.phase`, `is_default`), which drives the "pros nearby" counts and which workers see new jobs. Search (`OpenSearch`) is also unwired and has no button.

## 10 Nov: material bill any time until completion (Shariq)

- Built: `attach_material_bill(job, path)` (migration 0045, local until pushed): the worker files or replaces the bill photo while the job is quoted, scheduled or in progress; `complete_job` accepts the attached bill. pgTAP `attach_bill_anytime` (49 assertions). Worker app: a "Material bill" card on Job status (Add / Change bill photo), the Complete Job prompt only asks for a photo when none is attached.
- **For Shariq (customer app):** show the bill in view quote: `resident_quotes.material_bill_path` (a `job-media` path; the customer may read it, sign it like the job photos). The column is empty until the worker attaches a bill. No push is sent when a bill is attached (the screen shows it on its next load); say if a "bill added" notification is wanted.
- Pending Shariq: is the bill still required at Complete Job (today: yes, when the quote has materials above 0)?

## 11 Nov: security hardening follow-ups (docs/SECURITY.md section 18)

- Not built, needs a design decision: a **fresh SMS code before a worker records cash** (cash is write-once, so a stolen worker session could record a wrong amount). It needs a server-side "fresh login" rule for workers similar to the admin step-up. Recommended before real users.
- Optional, needs a new native build: **app lock** (phone PIN or fingerprint after 2 minutes in the background, `expo-local-authentication`) and **screenshot blocking** on ID-photo and bill screens (`expo-screen-capture`) in the worker app.
- Owner actions: rotate the Brevo key and Expo token; delete `apps/admin/.env.local-backup`; create the Turnstile keys and set them in Vercel (migration 0048 was applied to DEV on 11 Nov).

## 13 Nov: admin portal go-live (decisions and owner items)

- **Decision (user): should the portal email staff invites?** Today `invite_staff` shows a one-time link once on screen and the admin sends it by hand. Emailing it needs the mail provider (same as the sign-in code).
- **Done (user, 14 Nov): step-up for verification decisions and four more actions** (migration 0049, on DEV): `admin_decide_verification`, `admin_report_decide`, `admin_set_review_hidden`, `admin_job_resume` and `admin_send_message` now need a code typed in the last 15 minutes. The decision form keeps the checklist and reason across the code page. Audit of 13 Nov, findings 1, 4, 5, 7. Still open from that audit: the production blockers (Twilio Verify, authenticator-app 2FA and session limits need a paid plan or Twilio credentials; Supabase CAPTCHA stays off on purpose), and the `minimatch` dev-tooling advisory (no patched 10.x release; npm 10.9.3 cannot apply the override cleanly).
- **Decision (user): is the GitHub repository meant to be public?** It is public today and holds architecture, security notes and test plans. An exposed Brevo key and Expo token were found earlier. Scan the history for secrets before deciding; switching to private is a one-click change in GitHub settings. Creating GitHub Release pages also needs the user's explicit OK while it is public.
- **Decision (user): delete the extra branches `admin-portal` and `worker-app`?** Releases are tracked by tags (docs/RELEASES.md); the two branches (both at 5d2b4a1) were created on request and are not needed.
- **Owner actions blocking the live check:** Vercel project (root `apps/admin`) and its environment variables; Cloudflare Turnstile site key (public) and secret key (Vercel only); a new mail provider key set as a Supabase function secret (rotate the exposed Brevo key); a DEV admin email that can receive codes; rotate the Expo token; delete `apps/admin/.env.local-backup`.
- **Not proven yet:** real emailed sign-in code, Turnstile on a live site, documents and voice notes from real uploads on hosted DEV, screens narrower than about 1000 px.
- **Customer app (Shariq):** PR #14 (show the material bill photo) and PR #15 (no flash of the sign-in screen for a signed-in user) are open for review; PRs #9 to #12 are still unmerged.
- **Push:** a closed-app push from a job posted in the customer app still has to be re-proven on the phone (a test push worked; the first real one went to an old device token).
- **Admin audit findings left (low):** every detail-page view writes an audit row (duplicates on reload); the portal's own database calls have no timeout; the jobs list search has no trigram index (fine below about 50,000 jobs).

## 14 Nov: report tracking, suspension notices and verification reasons (migration 0053, applied to DEV)

- **Done (user approved, 14 Nov):** migration 0053 (and 0051, no-expiry sessions) applied to hosted DEV, `send-push` deployed (v6), types regenerated from DEV. Still to do on a phone: walk docs/TEST-PLAN.md "Report tracking" and "Verification decisions" (real pushes, the banner, live status screen).
- **For Shariq (customer app):** show the resident's own reports with `my_reports(p_limit, p_offset)` (same fields as the worker app, see docs/DB-API-DESIGN.md); handle the notification types `report_received`, `report_in_review`, `report_resolved` (payload `outcome`), `account_suspended` (`message`, `until`) and `account_reactivated` (`expired`); a resident can no longer read `reports.action`, `action_reason`, `against_id` or `assigned_to` directly (the app does not read them today).
- **Decision taken (user, 14 Nov):** suspensions can have an end date (1 to 365 days) and lift themselves; the reporter table columns are closed. Open: whether a report decision "suspend" should also ask for days (today it is open-ended); whether the reported person should also hear that a case was opened against them (today they hear only warnings and suspensions).
- **For Shariq (customer app), verification:** the `verification_decided` notice now has `payload.reason` (what staff wrote for ask_for_changes, visit_hq, reject) and is pushed with that text; show the reason from the notice or from `profiles.verification_reason` (status `needs_changes`) where the resident fixes the application, and refresh the profile when a notification arrives so the screen does not stay on "pending".

## 15 Nov: a worker who is in the middle of a job may still take another, and tells the customer how long the current one will take (migration 0057)

- **Decision (user, 15 Nov):** a worker with a job in progress keeps seeing and can accept other jobs. The system notices he is busy, notifies him, he taps it and a popup asks how many minutes his current job needs (he types it, for example 15, 20, 30). It then goes to the customer, who waits or replaces the worker. This replaced a first hard block (0056) and a first version that asked before accepting.
- **Built:** `accept_job` goes through for a busy worker but holds the quote (`quotes.busy_eta_pending`, hidden from the customer); `busy_eta_needed` notice to the worker (push wording in send-push templates, in-app text, taps open the job); `set_busy_eta(quote, minutes)` (5 minutes to 3 days) releases the quote to the customer with `busy_eta_minutes` in `resident_quotes` and in the `quote_received` payload; a held quote is withdrawn after 30 minutes without an answer (cron every 5 minutes, `busy_eta_expired` notice); one held quote per worker; `start_job` refuses a second job in progress.
- **For Shariq (customer app):** show the estimate next to the price and visit time, for example "Worker is busy with another job, free in about 20 minutes" (read `busy_eta_minutes`, minutes; ignore null). Optional: the quote notice already carries `busy_eta_minutes`. Before accepting the customer can reject the quote (job opens again); after accepting, "Replace worker" works until the work starts. No customer-app change is built yet; it needs a branch and a PR in the customer repository.
- **Open (user):** (1) the estimate is minutes counted from the moment the worker answers; the customer app should probably show how long ago it was given. (2) 30 minutes to answer before the quote is withdrawn: right? (3) Should a worker be stopped from starting a second job while one is in progress? Today `start_job` refuses ("finish the job you have started before starting another"). (4) `send-push` must be deployed for the two new worker push texts (asks first).

## 15 to 16 Nov: admin portal go-live blockers and decisions

- **Blocker (owner):** Brevo "Authorised IPs" is on, so the `admin-2fa` function cannot send the sign-in code (Brevo 401 "unrecognised IP address"). Turn IP blocking off at app.brevo.com/security/authorised_ips. Then (me): list the account's verified senders (`GET /v3/senders`), set `ADMIN_MAIL_FROM` to one (a secret set when the owner asks), and the owner signs in once; I check DEV for the code request. If IP blocking must stay, use another mail provider (Resend or similar).
- **Not yet proven live:** a real emailed code on the deployed site, the "Let them apply again" card on deployed data, the busy-worker popup on a phone, customer PR #17 and #16 on a phone.
- **Decisions open (owner):** a custom domain for the portal (Chrome Safe Browsing flagged the vercel.app address); the 30-minute answer time for a busy worker; whether starting a second job should stay refused; hour wording on the customer app for the estimate; emailed invites; the authenticator app as a stronger option for production (the 0052 functions still exist).
- **Stale and to fix:** ~~`scripts/challenge-admin-local.mjs` tests the authenticator flow~~ (done 18 Nov: replaced by `scripts/challenge-admin-session-local.cjs`); `npm run safety:prod-ready` still asks for the authenticator setting; `docs/SECURITY.md` sections written before 15 Nov may still describe the authenticator.
- **Worker build:** a current worker build is needed on the phone (the 7 Nov emulator build is old). Local Android builds fail because the NDK folder under `%LOCALAPPDATA%\Android\Sdk\ndk\27.1.12297006` is a half install (no `source.properties`); fixing it means re-downloading about 1 GB through the SDK manager. EAS cloud builds queue on the free plan. Expo Go from source works without a build (`npx expo start --go --lan --port 8081`; the server was stopped for low memory and is not running).

## 16 Nov: busy workers, one visiting time, reminders, calls (migration 0058, on DEV; superseded in part by 0059 on 17 Nov)

- **17 Nov update:** migration 0059 (the customer picks the visiting time, the worker only quotes a price) replaces the worker-picks-time part; see DECISIONS 17 Nov. Shariq: the customer app must let the customer pick a date and one visiting time.
- **State:** migration 0058, worker-app changes, `send-push` template `job_reminder` and the tests are committed and on DEV (0058 and 0059 applied, `send-push` v9 current, checked 17 Nov). Still to do: a new worker build on the phone.
- **For Shariq (customer app):** (1) when posting a job show **date and one visiting time** (the job still has `window_from`/`window_to`; send only `window_from`, leave `window_to` empty or one hour later, and show only the start). (2) Quote cards: show the worker's visit as one time (`visit_start`); `visit_end` is always start + 1 hour. (3) Keep a **Call** button on the accepted quote and on the job in every later state (`resident_quotes.worker_phone` is filled while the quote is accepted). (4) A busy worker's quote now arrives at once with its visit time; `busy_eta_minutes` stays null for new quotes (PR #17 can stay, it just shows nothing). (5) Notification type `job_reminder` goes to workers only.
- **iOS push (owner + Shariq):** the server side is ready (FCM message already carries an `apns` block). Still needed: an **Apple Developer account**, an APNs key uploaded to the Firebase project, `GoogleService-Info.plist` for both bundle ids, and an iOS client that gives the server an **FCM token**. `Notifications.getDevicePushTokenAsync()` returns the raw APNs token on iOS, which FCM cannot use, so the iOS build needs `@react-native-firebase/messaging` (or the Expo push service for iOS only): a native change and a new build, decision for the owner. Today the app registers tokens on Android only on purpose; `UIBackgroundModes: remote-notification` was added to the iOS config so the build is ready. No code was added that registers an iOS token the server could not use.
- **"Requote option not appearing" (CONFIRMED present 17 Nov: the owner saw "Change quote" in the app; the earlier report was an old build or an already-changed quote):** the "Change quote (once)" button exists in the code (status screen of a quoted job, one change per quote) and is covered by tests and the attack drill (G1 to G9). The phone's build was probably from before 9 Nov or the quote had already been changed once. To confirm on the phone with a current build; if the owner wants **more than one** change, or a change after the customer rejects, that is a rule change (DECISIONS: no re-quote after a rejection).
- **Assumptions to confirm (owner):** (1) "same day" is the Karachi calendar day of the booked visit time of both jobs; an older job still running past midnight blocks a job of the next day. (2) A visit booked less than one hour ahead gets no reminder. (3) The one-hour end of the stored window is only a placeholder for the database; if staff or customers should see an end time, tell me.

## 17 Nov: customer app PR #18 leftovers

- PR #18's worktree (`C:\Users\Abdullah Ali\dha-tmp-call`) had **uncommitted "no ASAP when posting a job" edits** (PostJob*.kt) from the 16 Nov session. FINISHED and pushed to PR #18 as 9cf3e0d on 17 Nov: the post and edit form always needs a date and one visiting time; the 4 PostJobViewModelTest tests were fixed; all 204 jobs tests pass. An old as-soon-as-possible job opened for edit must get a date before saving. Unused strings (`post_when_day`, `post_when_asap_hint`) were left in strings.xml; `post_when_asap` is still used to label old jobs.
- The customer app (PR #18) has never been run on a phone; the worker app's Customer details page and call helper need a new EAS build on the phone to be seen.
- PR #17 should not be merged (new quotes carry no finish-time estimate since 0058).

## 20 Nov 2026: worker Settings, for Shariq

- Settings reverses two earlier locks on purpose (owner decision 19 Nov): a worker may change the sign-in phone (code to the new number; 0034 and Shariq's 6 Nov "no change-number feature") and may edit the name after approval (audited, staff see it under Worker requests). Please confirm.
- The number-change code goes by SMS (Supabase default) while the sign-in code is WhatsApp: check when Twilio goes live.
- Terms and Privacy Policy rows are "Coming soon" (no pages exist). Staff get no push or email for new worker requests (badge and page only). Verification status is per application, not per file (no per-file verdict in the database).
- Nothing in Settings or the portal pictures has been tried on a phone or in a browser yet.

## 20 Nov 2026: admin password reset and test setup (owner items)

- Give the admin safety guide to every admin and have them turn on 2-Step Verification for their email (the main protection for the shared-inbox weakness).
- Production Supabase project still does not exist; DEV is the only real database (free tier, fake data). When it is created: apply all migrations, deploy `admin-2fa`, `admin-password-reset` and `send-push`, set `TURNSTILE_SECRET_KEY`, `ADMIN_MAIL_API_KEY`, `ADMIN_MAIL_FROM`.
- Not yet confirmed by the owner on the live site: the 0069 behaviour (no second code right after a reset) and the worker My jobs cards (needs a new phone build).
- The hosted TEST project has a odd dashboard name (pasted text); the owner may rename it.
- Live portal speed (cold starts, Vercel Pro) and a custom domain remain open owner decisions.

- 20 Nov, worker Open jobs: Newest / Nearest and Within X km are built (docs/DECISIONS.md 20 Nov). Distances are phase-level estimates; exact distances need the customer app to send a job location (Shariq). Phase centres in `features/feed/distance.ts` are approximate: please check them. Needs a new native build on Android because of `expo-location` (iPhone Expo Go already has it).

## 21 Nov 2026: demo week (owner and Shariq items)

Plan and bug log: [DEMO-SCRIPT.md](DEMO-SCRIPT.md). Decisions: DECISIONS.md 21 Nov.

| # | Item | Who | Status |
|---|---|---|---|
| 1 | **Apple Developer account** ($99/year) is bought next month, so the demo has no signed iOS build and no iOS push. iPhone demo: worker app in Expo Go, customer app from Shariq's Mac with a free Apple ID (installed the day before, 7-day certificate). | Shariq | Waiting; plan adjusted |
| 2 | **Customer PR #17** (a busy worker's time on the quote) is open with merge conflicts, and it is needed again because migration 0070 brought the estimate back. A rebased copy is in the local branch `abdullah/busy-time-rebased` in `C:\Users\Abdullah Ali\dha-tmp-busy` (one commit on Shariq's `main`; not pushed; not compiled). Shariq reviews and merges (in a few days, owner 21 Nov); the owner says when to push the rebased branch. Without it the customer does not see the estimate. | Owner, Shariq | Waiting |
| 3 | **Forgot password** on the live portal after `TURNSTILE_SECRET_KEY` was set on DEV (21 Nov): request a code once to prove it works (it emails a real code). | Owner | Not tested |
| 4 | **Per-IP rate limit** on `/signin*` (Vercel firewall rule, plan permitting). Not needed for a demo. | Owner | Decide before real use |
| 5 | **Keyboard on Report a problem and Support (iPhone):** the Send button is again at the end of the form. Proposed: scroll the focused box above the keyboard and add a Done button. | Owner | Waiting for a yes |
| 6 | **Copy the `server-only` change** to the standalone portal repository and push `main` (a push deploys on Vercel). | Owner | Waiting for a yes |
| 7 | **Twilio WhatsApp cost and approval** are the biggest unknowns for launch; the sender approval can take days to weeks. For the demo use the dashboard test numbers. | Owner | Open |
| 8 | **Old keys to rotate:** the Expo token and the old Brevo key (from the 13 Nov list). | Owner | Open |


## 22 Nov 2026: DHA fee and dues (for Shariq and the owner)

| # | Item | Status |
|---|---|---|
| 1 | The fee ships OFF. Decide the real percent and minimum (the owner mentioned 15 to 40% and Rs 50 to 60), set them in Settings > DHA fee and dues, enter where workers pay, and turn the helpline on (the suspended screen needs it for Call and WhatsApp). | Owner and Shariq |
| 2 | **Tax and legal:** a fee DHA collects probably needs business registration and sales tax on services (Sindh); ask an accountant before launch. | Owner |
| 3 | **Automatic suspension** (when a due runs past its days) is not built; staff suspend by hand. Needs a rule for the grace period and for reactivation. | Later |
| 4 | A payment screenshot is required and staff check it by hand (built, 0073). An in-app payment (JazzCash / Easypaisa API) is not built; the worker pays outside the app and enters the transaction ID. | Later |
| 5 | A literal sign-out of a suspended worker to the sign-in screen (instead of the locked Suspended screen) needs a saved copy of the dues info on the phone. | Owner decides |
| 7 | **Refund / reversal of a confirmed payment is not built.** The product has no refunds; an overpayment becomes credit that covers later dues, and a confirmed payment cannot be corrected in the portal. Optional: a staff "Reverse payment" button. | Owner decides |
| 8 | **The DEV fee is ON for testing** (20 / 50 / 5 days, placeholder accounts). After the owner says the full test passed it goes back to 0 (dha_fee_percent and dha_fee_min); real activation needs the owner’s go-ahead. | Owner |
| 9 | Not yet checked live: the warning message, the overdue state, the daily reminder, push notices for dues on a real Android build, and the customer view in Shariq’s app with the fee on. | Shariq and owner |
| 10 | A Copy button for account numbers needs a native build (expo-clipboard); today the number is selectable text. | Later |
| 6 | The customer app needs no change (the fee is inside the quote). Quotes already open when the fee is switched on keep fee 0. | Info |

## 24 Nov 2026: screenshot check of dues payments (migration 0080, services/screenshot-reader)

| # | Item | Status |
|---|---|---|
| 1 | Shariq: is an open-source OCR (PaddleOCR) running on our own server what he means by "our own SDK, no 3rd party"? | ANSWERED by Shariq 25 Nov: "It's okay to use libraries. Just don't share images outside of our system." (see DECISIONS 25 Nov) |
| 2 | **Where the reader runs:** a small Linux server and a name (subdomain) pointing at it. Not chosen, not priced (a basic server is probably a few dollars a month; measure PaddleOCR's memory and speed there). | Owner and Shariq |
| 3 | The owner or Shariq sets the secrets on the server (`SUPABASE_SERVICE_ROLE_KEY`, `READER_WEBHOOK_SECRET`) and in each Supabase project's Vault (`reader_url`, `reader_secret`). Never by Claude. | Owner |
| 4 | **Accuracy gate:** 30 to 50 small transfers between own accounts (right, wrong amount, wrong account, old date, repeated ID, edited; each app). Target 95% of amounts and transaction IDs read correctly; unsure must be "could not read". The label sets per app are starter sets until then. | Owner |
| 5 | 0080 is applied on DEV (24 Nov). The demo seed `supabase/dev/seed_dues_checks.sql` is NOT run: DEV has no pending payments. Send 4 small test payments with a screenshot from the worker app (or the demo data), then run it for the Fri 27 Nov demo. Standalone portal pull request #1 waits for review (merging deploys on Vercel). | Owner |
| 6 | Free upgrade for later: match payments against DHA's own bank / JazzCash / Easypaisa statement export. Which receiving accounts can export a statement or send alerts? | Owner and Shariq |
| 7 | One sentence for the worker in My Dues that the screenshot is read automatically (worker app text, ships with the next worker build). | Owner decides |

## 26 Nov 2026: after Shariq's WhatsApp (reader off, QR flow second priority)

| # | Item | Status |
|---|---|---|
| 1 | Shariq's first priority (probably in his 15 second voice note of 26 Nov, 1:29 AM, not written down) | Owner to tell me |
| 2 | QR dues flow ("Verify payment"): ANSWERED 26 Nov by the owner from Shariq: it is the P2M integration, done LATER after DHA is onboarded; for now DHA staff approve dues by hand. | Closed for now |
| 3 | QR dues flow: where the QR comes from: decided when P2M onboarding happens (the provider supplies it). | Later |
| 4 | QR dues flow: replace or sit beside the screenshot form: decide at P2M time. | Later |
| 5 | Reader is OFF: hide the "Not checked yet" badge in the admin Dues queue until it is switched on? PR #1 (standalone portal) is NOT merged meanwhile. | Owner |

## 26 Nov 2026: items added at the end of the day

| # | Item | Status |
|---|---|---|
| 6 | Standalone portal PR #2 ("Last payment" line on the worker Dues tab): merge it? Merging deploys to Vercel; no database change. | Owner |
| 7 | Standalone portal PR #1 (screenshot-check badge): keep it unmerged while the reader is off (every payment would say "Not checked yet") | Owner agrees or decides |
| 8 | Make the support email on the Suspended screen a staff-editable setting (migration 0081 + Admin Settings field)? Today it is fixed in the app. | Owner, later |
| 9 | The DEV DHA fee (20 percent, minimum Rs 50) is still ON for testing: set it back to 0 when the owner says the dues test passed | Owner |
| 10 | P2M integration (QR and "Verify payment"): needs the payment provider, DHA's merchant account and a plan for how it sits next to the manual flow | After DHA is onboarded |
| 11 | If the reader is ever switched on: choose a server and domain, set `.env` and the Vault entries, merge PR #1, run the accuracy test on 30 to 50 real screenshots | Only if Shariq changes his mind |

## 26 Nov 2026: items added after the payment detail and the customer Worker details work

| # | Item | Status |
|---|---|---|
| 12 | Customer app PR #21 (Worker details mirrors Customer details): the owner checks it on the emulator or a phone; Shariq reviews and merges. No reviewer requested yet. No screenshot is attached to the PR (GitHub does not take images from here; the owner can drag one in; blur the phone and address in the worker-side reference). | Owner, then Shariq |
| 13 | The customer Worker details screen keeps About (voice, bio) and Performance below the three cards (not an exact copy). Remove them? | Owner |
| 14 | Job reminders switch is on both Profile and Settings > Notifications (owner wants it on Profile). Keep both, or only one? | Owner |
| 15 | Distance: today a phase-centre estimate; an exact distance would need job coordinates, hidden on purpose until a quote is accepted | Shariq |
| 16 | Payment detail: a payment is not stored per job, so what it paid is worked out oldest-first and can change if staff waive a due. Store the allocation per payment instead? | Shariq, later |
| 17 | Standalone portal PRs #1 (badge) and #2 (last payment) are still not merged | Owner |

## 28 Nov 2026: items from the phone testing

| # | Item | Status |
|---|---|---|
| 18 | Commit the Open jobs layout fix (`open-jobs.tsx`, uncommitted on `dev`) | Owner |
| 19 | Customer app PR #21: Visit time is shown raw (`2026-11-28 01:05`) and the "This job" rows run behind the navigation bar. Fix both on the PR branch (new commit, PR only)? | Owner, then Shariq |
| 20 | Install the newest worker build on the Motorola (EAS cloud build started 28 Nov; the phone has the 20 Nov build) and test the one-hour reminder on the real phone | Claude, after the build |
| 21 | A job that is reopened (after a replace or staff replacement) can send the same worker a second `new_job` notice (`private.notify_matching_workers` has no check for an existing notice). Add a dedupe? | Owner |
| 22 | Windows long paths (`LongPathsEnabled`) would let the worker app build locally; today we use EAS cloud builds | Owner, optional |
| 23 | DEV test data: cancel DW-2787 and DW-2788, close DW-2063 | Owner (ask first) |
| 24 | Standalone portal docs commit c5ce71f is unpushed (a push deploys on Vercel) | Owner, explicit go |
| 25 | Customer Settings (28 Nov): Terms and Privacy Policy rows say "Coming soon" because no pages exist. Who writes them (legal review) and where are they hosted? | Owner, Shariq |
| 26 | Customer Settings: account deletion is an email request to DHA support today. Decide the retention rules so a real deletion (what is erased, what is kept) can be built | Owner, Shariq |
| 27 | The customer app always shows the helpline 1092 and ignores the portal switch for the Customer app (migration 0082). Make the app read `helpline_enabled` (and the number), or remove the customer switch from the portal | Owner, then Shariq (customer repository) |
| 28 | Customer Settings has no "worker arrival" or "promotional" switch because the system sends no such notices. Add them when travelling/arrived statuses (Shariq) or promotions exist | Owner, Shariq |
| 29 | Booking time (29 Nov, migration 0085, on DEV): my defaults are arrival 8 AM to 9 PM, at least 30 minutes ahead, three requests for another time per quote, a window at most 6 hours wide, a worker who declines is out of that job, a job with no day (old ASAP) has no time to negotiate. Settings: `visit_first_hour`, `visit_last_hour`, `time_request_max_rounds`, `time_request_max_window_hours`. Confirm or change | Owner, Shariq |
| 30 | Old app builds: an old WORKER build quoting a job that has only a day gets a generic error (no time field); an old CUSTOMER build still posts with a time and keeps working. Both new apps must be released together | Owner, Shariq |
| 31 | `send-push` wording for the four new notices is written and tested but NOT deployed (needs the owner go). Until then the push for these notices is silent; the in-app notice still appears | Owner |
| 32 | Dues (30 Nov): add a "Paid from your credit" label and a visible credit line on My Dues? The owner twice saw a due marked paid without paying a rupee; both times an earlier test payment had left credit that paid the next due, which is correct by design | Owner |
| 33 | Overdue and auto-close (29 Nov, 0088): the overdue marker appears 2 hours after the agreed time (fixed in both apps), auto-close is OFF (`visit_auto_close_days` = 0). Confirm the 2 hours, and decide with Shariq when to switch auto-close on | Owner, Shariq |
| 34 | **Decided 1 Dec 2026 and built (migration 0089, applied on DEV).** Workers have `W-2001...` and residents `R-2001...` (`profiles.code`, permanent, unique); staff find a person by name, phone, CNIC or code; the worker app Profile shows the worker's own code. The formats `W-1042` / `R-2087` first offered here, and `DW-W-0001` / `DW-R-0001` from an outside blueprint (5 Dec), do not exist and were never decided. **Still open:** showing the code in the customer app (a PR to Shariq's repository) | Owner, Shariq |
| 35 | The dues screenshot check is built in the monorepo but kept out of the standalone portal (reader OFF). Ship it, keep it parked, or remove it? | Owner, Shariq |
| 36 | Customer app time picker: does "Ask for another time" stop at daytime hours? Since 0091 (2 Dec) a worker may arrive at any hour of the chosen day (at least 30 minutes from now); a customer window must still end by 23:00 the same day | Shariq |
| 37 | Customer app: how does it show the new `bill_attached` notice (0093, 2 Dec: the worker attached or replaced the material bill)? It should open the job and show the bill on the quote | Shariq |
| 38 | Arrival on the NEXT day when it is too late on the customer's day (option B, not built): today the worker must ask the customer to post again | Owner, Shariq |
| 39 | Crash logging (production-readiness audit, 3 Dec): log crashes into our own Supabase table, or use a service such as Sentry (third-party rule)? The error screen itself is built | Owner |
| 40 | pgTAP `lifecycle_edges` took 987 s on hosted TEST (others 6 to 8 s). **Checked 3 Dec: not reproduced** (alone 7 s; full run of 61 files all passed in under 10 minutes). Most likely a one-off network or CLI stall on the hosted call, not a slow query. Closed unless it happens again | Claude (closed) |
| 41 | Revoke migration 0100 (5 Dec audit): take `anon` privileges off `cron.*`, `extensions.*` and `storage.*` objects and off the trigger functions `audit_log_immutable`, `cash_records_write_once`, `set_updated_at`? Nothing is exploitable today (the API does not expose those schemas; the live DEV probe sees 0 tables and 0 functions); this is defence in depth and needs a DEV push | Owner (go) |
| 42 | Supabase Auth minimum password length is 6 in `config.toml`; the portal and the database already require 12. Set 12 in the hosted dashboard (Authentication, Policies); I could not see the hosted value | Owner |
| 43 | Deploy `admin-2fa` and `admin-password-reset` with supabase-js 2.118.0 (committed `2c37bdd`, deno tests 15 and 17 pass, not deployed). After the deploy: sign in once with the emailed code and try Forgot password once | Owner (go) |
| 44 | Rotate the Expo token and the old Brevo key (still listed as owner items); restrict the Firebase key; 2FA on the Vercel and GitHub logins | Owner |
| 45 | The repository is public and docs/SECURITY.md describes the defences in detail. Keep it public? | Owner |
| 46 | The customer app (Shariq's repository) was not tested by the 5 Dec audit; the database rules hold whatever the app does. Ask Shariq to run the same attack matrix through the app? | Shariq |
| 47 | Hosted settings the audit could not see: Vercel environment variables, Supabase Auth rate limits, leaked-password protection (needs Pro), Brevo and Firebase key ages. Check them in the dashboards; the audit also used simulated sign-in claims on TEST, not a real OTP login on DEV | Owner |

## 9 Dec 2026: Analytics

1. **Owner:** open the real Print / Save as PDF preview of Analytics > Monthly report and check page breaks (a simulated
   print layout at A4 width passed; the browser test tools cannot open the print dialog).
2. **Production:** no production Supabase project exists, so the production checks of docs/ANALYTICS.md section 13
   cannot be run yet; production deployment is not approved.
3. Not built (by design for now): scheduled or emailed reports, saved filters, charts in the exports.

## 11 Dec 2026: Analytics speed (load test, migration 0116)

1. DONE 12 Dec: the owner approved 0116 for DEV; applied (commit `d17eae3`).
2. **Owner:** Overview for 12 and 24 months still takes about 1.2 s on 40,000 jobs. Going under 1 s needs a daily summary
   table (more moving parts: a trigger or a nightly job, and its own tests). Build it now, or wait until real data grows?
3. **Owner:** production compute size. On the smallest free compute, 10 or more staff opening Dashboard and Analytics
   together hit the 8 s limit. Choose the paid size before release and re-run `scripts/audit/analytics-concurrency.cjs`.
4. DONE 12 Dec: all 75 pgTAP files passed on TEST one by one with 0116; the earlier single failure did not come back.

Items 2 and 3: owner, 12 Dec: not yet decided.

## 16 Dec 2026: price talks, overdue dues

1. **Shariq:** review and merge customer PR #28 (worker profile: phone and Call while the quote waits). Backend 0118 is on DEV, so it can be tried there now.
2. **Shariq / owner:** showing the worker's number before acceptance makes it easier to agree a deal off the app. Accepted by the owner on 16 Dec as the price of "the customer just calls the worker"; watch for it.
3. **Mentor (overdue DHA dues), docs/LATE-CHARGES-PROPOSAL.md section 0a:** Q1 keep "no late charges"? Q2 pause new quotes for overdue workers? Q3 from the due date or after a 2-day grace? Q4 does a pending payment that covers the amount lift the pause? Q5 a late charge later only if collection does not improve? Q6 minimum overdue amount that pauses. Nothing is built.

## 19 Dec 2026

- **Owner steps for the sign-in ticket** (the function is deployed on DEV; the hook is not enabled; the setting is empty): Vercel `ADMIN_SIGNIN_TICKETS=on` and redeploy; sign out and in through the portal; then enable the hook on DEV; rollback = hook off. Still unverified: real Turnstile path, another device, rollback. Decide whether to go on or leave it off.
- **Drop the unused audit insert** in `custom_access_token_hook` (Supabase Auth rolls it back on a refusal) in a future migration; refusals are visible only in the Supabase Auth logs.
- **Done 22 Dec 2026:** CI now runs the deno tests of all four Edge Functions (`admin-password-reset` and `admin-signin-ticket` were missing).
- **Busy-worker drill** (`scripts/challenge-busy-worker-local.cjs`) is obsolete since 0085 and marked; rewrite for the worker-proposes-time flow only if wanted (pgTAP `worker_one_job_at_a_time` covers the rules).
- **Cancel invitation dialog** not seen live (no pending invitation on DEV); the code and tests cover it.
- **Customer app (Shariq's repo), from opencode's static review, not verified by me:** release build not minified and no Android backup rules (my PRs #19 and #20 still wait for Shariq).
- **Standalone portal package description** still says "authenticator-app code" (stale; the portal uses the emailed code).
- **Stale docs fixed 19 Dec:** ARCHITECTURE.md (repo tool, crash reporting), TESTING.md (CI exists). Others may still lag (PROJECT-OVERVIEW.md counts).
- **Shared TEST project:** another tool (opencode) reset it several times on 19 Dec; coordinate before running drills; after a reset re-run the ticket drill.

## 18 and 19 Dec 2026: worker app audit

- **Sign-out scope: ANSWERED 22 Dec 2026, this phone only** (`dev` `e117d54`).
- **Crash reports page:** staff can read `client_errors` only through `admin_client_errors`; a portal page needs building (both portal copies) if the owner wants it.
- **Customer app crash logging and offline bar:** not built (Shariq's repository, branch + PR only).
- **Phone test pending:** the 0124 to 0126 app changes and the offline bar need a new worker EAS build (free builds return 1 Jan 2027); the offline bar can be tried earlier in Expo Go.
- **`react-native-screens` 4.30.1** is installed where SDK 58 expects ~4.31.0 (older than this work); update only with a build test.
- **npm advisories:** moderate, build tools only (css-what, semver, minimatch); low risk.

## 20 Dec 2026 (404 pages)

- **Customer app 404 colours (owner):** built navy as designed (PR #31, `notFound*` tokens in `DhaColors`), but the customer app is green and gold. Pictures of both: `C:\Users\Public\p404\navy.png` and `green.png`. My suggestion: green until Shariq moves the app to navy (one edit of eight token values). Not decided.
- **Customer app 404 is unreachable today:** it is the Navigation 3 `entryProvider` fallback and nothing leads to an unknown key; a real phone test needs a temporary trigger in a local build (not to be committed) and Shariq's Firebase file from the vault (the owner runs `infisical login`). Ask Shariq whether he wants a route that exercises it, for example a "job no longer exists" case.
- **Worker 404 owner test:** in Expo Go (see docs/WORKER-APP.md); result not yet reported. Needs an EAS build to reach installed phones (free builds back 1 Jan 2027).
- **Sign-in ticket on DEV:** hook created, the owner's sign-in with the hook on is still unconfirmed (see the 20 Dec entry in docs/HANDOVER.md).

## 22 Dec 2026: worker app hardening, what is left

- **Lost phone:** a worker can no longer sign out another phone (sign-out ends only this one). Is a way to do that needed, for example by DHA staff?
- **Double-tap lock: DONE** on every form (`d29e220`).
- **Voice introduction: DONE** (`d29e220`, `features/work/voice.ts`).
- **Lost answer:** when a payment or quote was saved but the reply was lost, a retry says "already sent" or "no longer open". Nothing is sent twice; the wording could be kinder.
- **`useHome` and `useProfileSummary`** do not order their answers yet (the next reload corrects them).
- **`react-native-screens`** stays at 4.30.1 (SDK 58 expects ~4.31.0); update only with a build test.
- **Colour names** (`green` is navy, `gold` is sky blue) are left as they are.

## 22 and 23 Dec 2026: after the portal speed work

- **0140 to 0142** (delete unused files, analytics daily table, no new quotes while dues are overdue): on DEV and TEST. 0140 is OFF on DEV since the review of 23 Dec, 0142 is OFF; **0143** (false payments, worker banner) is on DEV and TEST; before a switch goes on see SECURITY section 32 and the note at the top of LATE-CHARGES-PROPOSAL (the mentor decides).
- **Owner:** **0144** (the 48 hours count from the last use, SECURITY section 32) is on DEV since 23 Dec. After at least two night runs there: may the file cleanup be switched on again?
- **My Dues while the quote pause is OFF:** the older text "You have overdue dues. Pay them to DHA now" also shows while a waiting payment covers the amount. Not changed.
- **Customer pull request #33** (crash logging) waits for Shariq. It merges cleanly with #32; it needs one forced crash on a phone with a release build. Its "Guards" check stays red until **#34** (one moved test file, Guards green, no conflict with any open pull request) is merged; best merged first.
- **Customer pull request #32** waits for Shariq. It conflicts with #23, #25 and #26, so the merge order matters. Not fixed there: times follow the phone's time zone, not Karachi; a half-filled post form is lost when Android closes the app.
- **Owner:** look once at Settings > Crash reports and System status; try the customer fixes on a phone.
- **`dw-cron-history-cleanup`:** done; "succeeded" on its first night (02:45 on 23 Dec, read on DEV).
- **Server place:** pages wait mostly for the way to Dublin. A shorter way needs the server and the database closer to Karachi; decide it together with the production project.

## 23 Dec 2026, night: after the worker rules and the unsafe report

- **Owner / DHA: a customer alerted DHA without a call. What should staff do instead of phoning?** For example call the worker, send a guard to the address, or call 1092 for the customer. When this is decided, the two general texts have to change too: the note above the Reports list (`ReportsView.tsx`) and the sign-in page (`SignInShell.tsx`) still say that unsafe reports are called at once.
- **Shariq:** customer pull request #35 (unsafe alert) is open; it conflicts with #25 in one line. Best order: #34, #32, #35, then the rest. #23 needs its phone-change part taken out; #9, #15 and #17 conflict with `main`.
- **Owner:** the file cleanup switch on DEV: ask from 25 Dec, after two night runs with 0144, and look at the list first (`private.storage_unused_files`).
- **Mentor:** may the quote pause be switched on (LATE-CHARGES-PROPOSAL.md, top)?
- **Sign-in ticket on DEV:** still no password sign-in with the hook on (one ticket, none used, read on 23 Dec). Check at the next one.
- **Phone test of the worker rules:** E2E-TEST-CHECKLIST.md, part 3.7, with the first build in January 2027.
- Answered since they were written: 39 (crash logging: own table, 0126), the crash reports page (built 22 Dec), CI for all Edge Functions (22 Dec).
