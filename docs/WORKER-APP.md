# Worker app (apps/worker): build record

Status at **5 Nov 2026**: all worker screens W01 to W08 and W10 to W18 are built and tested against the local Supabase stack; hosted DEV has migrations 0001 to 0030 and 0031 (claim-and-lock) once pushed, so the app also works against DEV. W09 (Direct requests) is out of the MVP. W01 uses phone + WhatsApp OTP; local development uses fixed test OTPs and sends no message. Committed and pushed to `dev` up to `1ea890b`, which includes the 5 Nov performance work (skeleton loaders, image caching and compression, paged lists, one-trip reads; see [PERFORMANCE.md](PERFORMANCE.md)). The 3 Nov screens (quote toggle, Complete Job bill, Rejected card, Introduction, status timeline) and the 5 Nov performance changes (skeletons, Show more, voice at 16 kHz mono, bill photo at 1280 px, profile picture) have unit and database tests but are **not yet tried on a real phone**. Pending design decisions and unconfirmed assumptions are in [OPEN-QUESTIONS.md](OPEN-QUESTIONS.md); the product rules are in [DECISIONS.md](DECISIONS.md).

## Stack and layout

- Expo SDK 58, Expo Router, TypeScript, React Native 0.8x, minimal npm workspace (no pnpm yet) with `packages/supabase` (generated `database.types.ts`).
- `apps/worker/src/app`: routes. `features/<area>`: pure rules (`rules.ts`, unit tested with `node --test`) plus hooks and injectable-client calls. `components`: shared UI. `i18n/en.ts`: all text (English first). `lib`: auth, profile context, Supabase client.
- Business rules stay in the database. The app prepares requests, maps refusals to friendly messages and shows state.
- One React copy: the app pins `react` and `react-dom` 19.3.0 (what Expo SDK 58 expects) and the root `package.json` has `overrides` so nothing installs 19.3.1 next to it (31 Oct). If `npm ls react` ever shows two versions or "invalid", fix that before building. Android is untested on a device.
- Profile picture: `components/ProfilePhoto.tsx` shows the worker's `profiles.avatar_path` (private `worker-media` bucket, short-lived signed URL cached in memory, initials until it loads or when there is none) on Home and Profile; Documents refreshes the profile after a new picture is uploaded. Not yet on every screen.
- W04 and the other status screens (visit HQ, rejected, suspended) have a "Check my status" button that reloads the profile; the route gate then moves an approved worker on without signing out. Real-time push of the decision comes with the notification work.

## Screens and the backend each uses

| Screen | Route | Backend |
| --- | --- | --- |
| W01 Sign in (phone/WhatsApp OTP) | `(auth)` | Supabase Auth |
| W02 About you, W03 Documents + references, W03b Your work + voice, W04 Under review | `about`, `documents`, `references`, `work`, `status` | `register_profile`, `add_verification_document`, `set_my_references`, `set_my_categories`, `update_worker_details`, `submit_for_review`, storage `identity` / `worker-media` |
| W05 Areas | `areas` | `set_my_areas` |
| W06 Home | `(tabs)/home` | `worker_feed` (count), `worker_jobs`, `notifications` (unread dot) |
| W07 Open jobs | `(tabs)/open-jobs` | `worker_feed` |
| W08 Job detail | `job/[id]` | `worker_feed`, `record_job_view` (no more `express_interest`: the button is "Accept this job" and opens W10); shows "When the customer wants you" (`worker_jobs.preferred_date`, `window_from`, `window_to`). A rejected or cancelled job cannot be opened (the database hides it). |
| W08b Job details (from W12 "Job details >") | `job/[id]?from=status` | same screen as W08; shows the worker's status chip, bar "Back to job status" + "Create quote" while still quotable, never "I will quote this job" |
| W10 Accept job (was Create quote) | `job/[id]/quote` | `accept_job` (claim-and-lock, 0031; asks "Accept this job?" first, then the job is Scheduled and the status screen opens): labour; With/Without materials toggle; with materials an itemised list (name + price, max 10) whose sum is the automatic "Material cost" (sent as `p_materials` and `p_materials_note`); no "Other" line; no bill and no visit time (a fixed box shows the customer's chosen time; the bill is uploaded at Complete Job) |
| W11 My jobs (Active / Completed / All) | `(tabs)/my-jobs` | `worker_jobs`, `cash_records`. Cards carry **no action buttons** (owner, 20 Nov): tapping a card opens W12 Job status, where Create quote, Start job, Mark complete and Record cash live |
| W12 Job status | `job/[id]/status` | `worker_jobs`, `job_interests`, `quotes`, `cash_records`, `cancellation_requests`, `start_job`, `complete_job` (+ bill photo to `job-media`) |
| W13 Record cash | `job/[id]/cash` | `record_cash_worker` |
| W18 Request cancellation | `job/[id]/cancel` | `request_cancellation`, `withdraw_cancellation_request` |
| W14 Report a problem / I feel unsafe | `job/[id]/report` | `file_report`, photos to `report-media` |
| W15 Notifications | `notifications` | `notifications`, `mark_notifications_read`, `clear_my_notifications` (Clear all, with a confirmation; migration 0035) |
| W16 Profile | `(tabs)/profile` | `get_my_earnings`, `set_available_today`, `set_my_categories`, sign out |
| Introduction (Profile row; Shariq 2 Nov) | `introduction` | voice introduction (same card and storage rules as W03b) plus a written "about" (max 500), saved with `update_worker_details(p_voice_intro_path, p_about)`. The about box is also on W03b. Needs migration 0021 on the database. |
| W17 Help and support | `help` | `app_settings` (helpline hidden until `helpline_enabled`) |
| Report a problem (from W17) | `report` | `worker_jobs`: "Which job is this about?" lists jobs that can be reported (started, up to 7 days after completion) and opens W14 for the chosen one |
| Live updates | hook `features/live/useLiveRefresh.ts` | Realtime on `notifications` (migration 0020) |

## Desktop browser preview (2 Nov 2026)

- Run `npm run web --workspace @dha/worker` (or `npx expo start --web` in `apps/worker`) and open the printed `http://localhost:8081`. The first build takes about a minute and the page is blank until it finishes.
- It is a preview for demos, not a designed desktop product: `components/WebFrame.tsx` shows the phone layout as a centred 430 px column when the window is wide. `lib/secureStorage.web.ts` keeps the session in `localStorage` (phones keep encrypted device storage). Uses `react-native-web`.
- Not checked in a browser yet: photo and camera picking, voice recording, signed-in screens. A real desktop layout would be a separate design task (the admin portal is the planned desktop product).

## Decisions applied (see OPEN-QUESTIONS.md for the ones to confirm)

- Privacy: before a quote is accepted a worker never sees a resident's name, phone, plot, address or lane; the customer shows as "Customer · Phase N" (design v74, 1 Nov). Call appears only on Scheduled and In progress. Notifications never contain these details (quote not selected: "The customer chose another worker for {job}."). The open-jobs views still return `lane`; it is hidden in the UI only. Helpline 1092 is hidden until DHA approves it.
- No distance filter, no "Nearest", no Requests tab (4 tabs), no "Call, then quote". A rejected worker cannot re-quote. Phone stored as +92 plus 10 digits.
- Cash is worker-only (9 Nov): recording the amount closes the job as `cash_collected` at once and the customer is asked to rate. The `cashRecorded` "waiting for the customer" state is kept only as a guard.
- Material bill photo required to complete a job whose accepted quote has materials above 0 (at Complete Job, never with the quote; 0026).
- Schedule: the customer chooses it. The worker cannot set or change it; the Scheduled screen says "Running late? Call the customer and tell them when you will arrive." An ASAP job has no time yet, so the worker is told to call the customer.
- "Not chosen" is shown as "Rejected" everywhere (card, chip, timeline, notice "Quote rejected"). A rejected job is a bare card that cannot be opened; a cancelled job is invisible and its notice reads "This job has been cancelled. Do not travel to the customer's address."
- The status timeline marks Completed green with a tick; Review stays pending until the customer reviews.
- Cancellation after acceptance is a request that staff decide (scheduled or in progress only).
- Reports: five worker reasons map to `rude_damage`, `unsafe`, `no_show`, `cash_price`, `other`; up to 3 photos; allowed from job start.
- Live updates use notifications as the trigger; job tables are not published to Realtime.

## Phone auth (30 Oct)

- W01 asks for a Pakistani mobile number and requests a six-digit code on WhatsApp. The code step verifies with Supabase `verifyOtp({ phone, token, type: 'sms' })` (Supabase calls the phone OTP type `sms` even when the delivery channel is WhatsApp).
- `auth.users.phone` stores the international number **without** the leading `+` (`923001234567`); `profiles.phone` keeps `+923001234567` for the app. The local seed follows both formats.
- Email sign-in is removed from the worker app. `profiles.email` is still nullable and the local resident seed still uses email; existing email accounts are linked by their auth user id, not by email, and need a one-time phone-link/admin migration if they are to keep signing in.
- `supabase/config.toml` (the file `supabase config push` sends) enables phone sign-up and has Twilio disabled with `env(SUPABASE_AUTH_SMS_TWILIO_*)` references only. The five static test OTPs and fake Twilio values exist only in the generated, git-ignored `.supabase-local/supabase/config.toml` that `npm run db:local` builds. Auth does not call the provider for test numbers, so no WhatsApp/SMS cost is incurred. The test numbers are fake and must never reach a hosted project; `npm run safety:supabase` fails if they appear in the tracked config.
- Production is not configured: it needs a real Twilio or Twilio Verify account with a WhatsApp sender/Messaging Service and the token stored as `SUPABASE_AUTH_SMS_TWILIO_AUTH_TOKEN` on the server. Do not use an ordinary SMS gateway as a substitute for WhatsApp.
- Worker approval is unchanged: phone sign-in only creates the auth session; `verification_status` and `account_status` still gate the feed, quotes and tabs.

## Migrations added for the worker app (all on hosted DEV)

| File | Content |
| --- | --- |
| 20261029000016 | `submit_for_review` no longer needs areas (areas are chosen after approval) |
| 20261206110000 | `submit_for_review` needs at least one area again (0107, reverses 0016; areas are picked on the Your work step) |
| 20261029000017 | `worker_feed.quote_count` |
| 20261030000020 | adds `public.notifications` to the `supabase_realtime` publication |
| 20261102000021 | `worker_details.about` and `update_worker_details(p_about)` (Introduction) |
| 20261103000022 / 23 | `replace_worker`, `worker_public_profile` (Shariq's drafts, fixed) |
| 20261103000024 | quote material bill column (superseded by 0026, unused) |
| 20261103000025 | customer-controlled schedule; rejected and cancelled jobs hidden from workers |
| 20261103000026 | actual material bill required at `complete_job` when the quote has materials |
| 20261105000027 | performance: `worker_feed.thumb_paths`, `worker_jobs.cash_recorded`, faster `worker_jobs`, `notifications_unread_idx` |
| 20261105000028 | performance: query indexes (`worker_categories`, report children, `reports.against_id`) |
| 20261105000029 | performance: feed matching rules as plain SQL so indexes are used |
| 20261105000030 | audit fix: filed material bills cannot be deleted; `complete_job` checks the bill file exists |
| 20261105000031 | claim-and-lock: `accept_job` (price + lock in one transaction); also fixes the stale `cash_records` row left by Replace worker |
| 20261106000032 | security hardening: upload gate and file caps, `worker-media` readable only by owner, staff and a resident with a quote from that worker, text and amount limits |
| 20261106000033 | authentication hardening: strict JSON for references, contact phone = verified login phone (trigger), unique phone, race-safe `register_profile` |

Hosted DEV is at 0030 (0016, 0017 and 0020 pushed on 31 Oct; 0021 to 0026 on 3 Nov; 0027 to 0030 on 5 Nov). Two proposals are unapplied in `supabase/proposals/`: 0018 lock identity during review, 0019 owner delete and read of identity files (needs a privacy decision). Run them with `bash supabase/proposals/run_proposal_test.sh`.

## Run it locally

**Update 20 Nov 2026:** Docker and the local stack are retired (no Docker). The steps below are history; the apps use hosted DEV and tests use the hosted test project (see docs/ADMIN-PORTAL.md, "Testing without Docker").

1. Docker Desktop running, then `npm run db:local -- start` (API `http://127.0.0.1:55321`, Mailpit `:55324`, Studio `:55323`). After changing `[auth.sms]`, run `npm run db:local -- stop` and `-- start` so Auth reloads it. Do not use a plain `supabase start`: it has no test OTPs.
2. `apps/worker/.env` (gitignored) holds `EXPO_PUBLIC_SUPABASE_URL` (the PC's LAN address, port 55321) and the local anon key. Windows Wi-Fi must be a Private network with firewall rules for ports 8081 and 55321.
3. From `apps/worker`: `npx expo start --lan`; open the QR code in Expo Go. Enter one of the local numbers below and its fixed code. No WhatsApp message is sent locally.
4. Local test data (fake, local only), applied with `docker exec -i supabase_db_dha-works psql -U postgres -d postgres [-v phone=...] < file`:
   - `supabase/dev/seed_open_jobs.sql`: fake resident and 6 open jobs; `seed_job_photos.mjs` adds photos and a voice note.
   - `supabase/dev/seed_phone_workers.sql`: approved, pending, suspended, rejected and no-profile phone accounts.
   - `supabase/dev/approve_local_phone_worker.sql -v phone=+923...`: approves a phone test worker.
   - `supabase/dev/seed_worker_journey.sql -v phone=+923001234567`: puts the approved worker into every job state plus 3 notifications (safe to re-run).
   - Email-based helpers remain for older local accounts: `approve_local_worker.sql -v email=...` and `seed_worker_journey.sql -v email=...`.

### Local test OTPs

| Phone | Code | Account |
| --- | --- | --- |
| `+923001234567` | `123456` | approved, active (use the journey seed) |
| `+923211234567` | `654321` | pending review |
| `+923331234567` | `112233` | suspended |
| `+923451234567` | `445566` | rejected |
| `+923561234567` | `778899` | no profile (starts at W02) |

These numbers are accepted by Auth without a provider call because `npm run db:local` adds them as `[auth.sms.test_otp]` to the generated local config (list in `scripts/lib/local-config.mjs`). They are not in `supabase/config.toml` and must never be enabled on hosted DEV or production.

### Real SMS on the local stack (optional, with a Twilio trial account)

To see a real code arrive on your own phone while developing:

1. In Twilio: note the Account SID and Auth Token, create a Verify service (Verify > Services, Service SID starts with `VA`), and verify your own phone number (a trial account can only text verified numbers; check SMS geo permissions allow Pakistan).
2. Fill the three values in `.env.twilio.local` at the repo root (git-ignored through `.env.*`; a fresh clone must create it with `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, `TWILIO_VERIFY_SERVICE_SID`; `TWILIO_MESSAGING_SERVICE_SID` is the alternative to Verify). Never paste them in chat or commit them.
3. `npm run db:local -- stop`, then `npm run db:local -- start`. It prints "real SMS through Twilio". The values reach Supabase only through the process environment (`env(...)` in the generated config); nothing is written to a file.
4. In `apps/worker/.env` set `EXPO_PUBLIC_OTP_CHANNEL=sms` (default `whatsapp`) and restart Metro with `npx expo start --lan -c`. Sign in with your own real number: Twilio sends the code. The five fixed numbers above still skip sending. A new number has no profile yet: finish onboarding, then approve it with `approve_local_phone_worker.sql -v phone=+92...`.

The SMS channel is for development. WhatsApp stays the product channel; its production setup (Twilio plus a Meta-approved sender) is in HANDOVER.md. Verified 31 Oct with dummy values: Auth reaches Twilio and returns Twilio's authentication error, and fixed test numbers keep working.

## Checks (last run 3 Nov, all green; the end-to-end scripts below are from 30 Oct)

- `npm run worker:typecheck`, `worker:lint`, `worker:test` (202 unit tests).
- `supabase test db`: 676 assertions in 18 files, including `replace_worker_profile` and `schedule_and_hidden_jobs` (worker files: `worker_app_prep`, `worker_documents`, `worker_feed_open_jobs`, `worker_job_detail`, `worker_quote`, `worker_work_step`, `worker_my_jobs`, `worker_cash_cancel`, `worker_report`, `realtime_publication`). `supabase db lint --local`.
- Local phone auth smoke test (30 Oct): `signInWithOtp({ channel: 'whatsapp' })` and `verifyOtp({ type: 'sms' })` succeeded for the seeded approved number without a provider call; the approved worker saw the feed; pending returned no feed; the no-profile number registered a profile with `email = null`.
- `npx expo export --platform ios|android` bundles.
- End-to-end scripts drive the real RPCs and storage with the app's own functions. They are kept outside the repo; known non-bugs: one assertion in the Stage A script was too strict, and "staff are notified" is 0 locally because no admin profile exists.

## Open items

- UI movement ("the layout moves here and there"): not reproduced; waiting for a screen recording or a description of the screen and motion.
- Test the 3 Nov screens on a phone; for hosted DEV demos run `supabase/dev/hosted_dev_fake_open_jobs.sql` in the dashboard SQL Editor (4 "[FAKE]" open jobs; cleanup SQL inside). Phone-test the 5 Nov performance changes too (checklist in PERFORMANCE.md). Six "[FAKE]" jobs DW-2010 to DW-2015 sit in DEV Open jobs and expire about 24 h after posting; they appear in Open jobs, not My Jobs (My Jobs lists only jobs the worker showed interest in, quoted or won). The claim-and-lock job flow (final per the user, 1 Nov) is not built yet; it waits on Shariq's answers (docs/OPEN-QUESTIONS.md). Any later migration goes to DEV only on explicit request.
- Decisions: the two proposals, W09 revisit, native vs designed tab bar, public repo, account email named in HANDOVER and SETUP.
- Not built: customer app (Shariq's), admin portal (starts next week or the week after, user 3 Nov) and the staff write RPCs (approve/reject, resolve reports, cancellation decisions, suspend).

## My reports and DHA notices (14 Nov 2026, migration 0053)

- **My reports** (Help and support, then My reports; route `/my-reports`): the reports this worker filed, newest first, paged, each with the kind, the job, a status chip and three steps (Submitted, Under review, Resolved), when it was sent and last changed. Resolved reports read "Action taken" or "Closed", never what was decided or who it was about. It reloads live when a notice arrives. Code: `src/features/myreports` (pure `rules.ts` with tests, `useMyReports.ts` calling `my_reports()`), screen `src/app/(app)/my-reports.tsx`.
- **Notices** (`features/notifications/rules.ts`): `report_received`, `report_in_review`, `report_resolved` (open My reports), `account_suspended` (reason and end date), `account_reactivated` (says when it ended by itself).
- **Suspended screen** shows the staff reason and the end date when there is one.
- The customer app (Shariq) needs the same: call `my_reports` and show the notice types above (see docs/OPEN-QUESTIONS.md, 14 Nov).
- **Changes needed:** when staff choose "Ask for changes", the sign-up screens (About you, Documents, Your work, References) show a banner under the step bar with what staff wrote (`components/ChangesNeededBanner.tsx`, rule `changesNeededReason`), until the application is sent again. The notice and the push carry the same text. Visit HQ and Rejected keep showing the reason on the status screen.
- **The status screen updates by itself:** it reloads when a notification arrives (a decision, a suspension or its end), so it no longer sits on "pending" until the check button is pressed.

## Busy worker: accept now, say how long the current job takes (15 Nov, migration 0057)

- A worker with a job in progress keeps seeing every matching job and may accept one. The claim goes through but the quote is held back, the worker gets a `busy_eta_needed` notification ("Tell the customer how long you need") and the job screen opens a popup (`components/BusyEtaDialog.tsx`): type minutes (5 to 4320) or tap 15, 20, 30, 45, 60, 90, then "Send to the customer" (`set_busy_eta`). "Later" closes it and the job screen shows a banner to reopen it. Tapping the notification opens the job (`notifications/rules.ts`, `opensJob`).
- Data: `useJobStatus` reads `quotes.id` and `busy_eta_pending`; `features/quote/busy.ts` has the pure rules (range, parsing, labels) with tests; refusals are mapped in `features/quote/submit.ts` (`busyEta`, `busyEtaFirst`) and `features/myjobs/actions.ts` (`anotherInProgress`).
- Rules: one held quote per worker; withdrawn after 30 minutes (notice `busy_eta_expired`); `start_job` refuses a second job in progress; the Open jobs screen is a plain feed again. The change-quote button (`status.tsx`, `canChangeQuote`) has existed since 9 Nov and shows only while the quote is `sent`, unchanged once, and the job is quoted; a build older than 9 Nov (the 7 Nov emulator build) does not have it.
- Push wording lives in `supabase/functions/send-push/templates.ts` (deployed as version 8).

## Settings (built 19 Nov 2026; migrations 0065 to 0067; decisions in DECISIONS.md 19 Nov)

Profile tab > Settings (or tap the profile header); approved workers only. Main screen `src/app/(app)/settings.tsx` (not `settings/index.tsx`: typed routes would call that "/settings/index"), sub screens in `src/app/(app)/settings/`: `personal` (name through `change_my_name`, photo, "Change my phone number"), `change-phone` (code to the new number, 60 s resend), `professional` (skills, years, about), `service-area` (links to the phases screen), `verification` (status per application, staff reason, replacement documents once approved), `notifications` (five real switches, enforced in the database), `privacy` (phone and how sign-in works; the "Phones signed in" list and "Sign out the other phones" were removed on 13 Dec by the owner, `4831863`; the 0067 database functions stay), `support` (message form, answers). Legal rows say "Coming soon". Logout confirms. Logic and tests: `src/features/settings/*` (rules, photo, phone, professional, requests, useUnsavedGuard). Staff side: admin portal > Worker requests. **Untested on a phone** (only automated tests); try it in Expo Go: `npx expo start --go --lan --port 8082` in `apps/worker` (the worker must be approved; Expo Go cannot receive push).

## Open jobs filters, Current job time and the keyboard (20 to 21 Nov 2026)

- **Open jobs (W07):** `Newest / Nearest` switch and a **Within X km** dropdown (`src/app/(app)/(tabs)/open-jobs.tsx`, `src/components/DistanceMenu.tsx`, rules in `src/features/feed/distance.ts`). The options are 1, 2, 3, 5, 10 km and Any distance (`RADIUS_OPTIONS`; unit tested). The dropdown opens under the button as a white card (chosen option bold green with a tick, soft highlight on the pressed row); a tap anywhere else closes it. It is drawn at the top of the screen and placed by measuring the button, because Android does not deliver taps to a child outside its parent's bounds. Distances are estimates from the phone location (or the chosen phases) to the middle of the job's DHA phase; the centres in `distance.ts` are approximate. Decisions: DECISIONS.md 20 and 21 Nov.
- **Current job time (W12d), a full screen** (`src/components/CurrentJobTimeScreen.tsx`, rules in `src/features/quote/busy.ts`, database migration 0070): shown after the price is filled in, only when the worker has a job in progress **and** the customer's visit is within `busy_estimate_window_hours` (6). It shows the job in progress and the job waiting, asks how much longer the current job will take (Yes/No first, "I will be free by the visit time", chips and a typed number), shows what the customer will read, and sends the answer with `accept_job(p_busy_eta_minutes)`. The phone's back button returns to the price form. Database enforcement and its attack drill: DECISIONS.md 20 Nov, `supabase/tests/busy_estimate_*.test.sql`, `scripts/challenge-busy-worker-local.cjs`. The customer app shows the estimate only once customer PR #17 is merged (it needs a rebase; a rebased copy exists locally in the branch `abdullah/busy-time-rebased`, not pushed).
- **Keyboard rule:** every `KeyboardAvoidingView` uses `behavior="padding"` on both platforms, because the app draws edge to edge and `adjustResize` no longer moves the screen on current Android. `src/lib/keyboardRules.test.ts` guards it (no iOS-only wrapper, a behavior on every wrapper, a wrapper on every screen with a text field). A fixed Send footer on Report a problem and Support was tried and **reverted** (the text box was squeezed to a sliver on an iPhone). Open: scroll the focused box above the keyboard and add a Done button.
- **Expo Go and iPhone:** push registration runs on Android only (`src/features/push/device.ts`), so the app starts in Expo Go on an iPhone, without push. A signed iOS build and iOS push wait for the Apple Developer account (next month).
- **Tests:** worker 328 (`npm run worker:test`), typecheck and lint clean (21 Nov).

## Save feedback (21 Nov 2026)

- **Keyboard:** the shared primary buttons (`PrimaryButton` in `components/AuthForm.tsx`, `BottomBar` and so `SaveBar` in `components/onboarding.tsx` and `SettingsParts.tsx`) call `Keyboard.dismiss()` when pressed, so Save, Send and Continue close the keyboard and take the cursor out of the box everywhere.
- **Saved toast:** `src/lib/toast.tsx` (`showToast(text)`, `<ToastHost />` mounted once in `app/_layout.tsx`) floats a green "Saved" pill over the top of any screen for about 2 seconds, so the confirmation is seen wherever the form is scrolled to (the old inline "Saved" line sat below the fold). Shown after a successful save that keeps the person on the screen: Settings > Personal details, Professional details, Introduction, the trades sheet on Profile, Areas when editing, and Support send ("Sent. DHA will answer here."). Steps that move on to the next screen (onboarding references, work, about) use the screen change as the feedback.
- **Guards:** `src/lib/keyboardRules.test.ts` fails if a primary button stops dismissing the keyboard, a screen with a Save bar does not call `showToast`, or the host is not mounted. Worker tests: 331.


## My Dues, the fee breakdown and the Suspended screen (22 Nov 2026, migration 0071)

- **Quote form (W10):** when the fee is on, a second card "WHAT YOU GET" shows Total quote (the customer pays this), Pay to DHA (percent of labour, or the minimum) and You get. The arithmetic mirrors the database (src/features/quote/fee.ts, unit tested; the rule is read from app_settings by useFeeRule). The cash screen says that DHA’s fee is part of the cash and how much the worker keeps.
- **My Dues (src/app/(app)/dues.tsx, src/features/dues/):** to pay now (red when overdue), next due, waiting payments, credit; where to pay (text staff set in Settings); the "I have paid" form (amount, JazzCash / Easypaisa / Bank, transaction ID); the worker’s payments (Waiting for DHA, Confirmed, Not accepted with the reason); every due per job (Due in N days, Overdue by N days, Paid, Waived). Reached from a "My dues" row on the Profile tab and from DHA dues notices and pushes. Route /dues is allowed for approved workers and, as the only other place, for suspended workers.
- **Suspended screen (src/components/SuspendedScreen.tsx, shown by status.tsx):** reason, end date, what the worker owes, Pay my dues, Call DHA support and WhatsApp DHA support (the helpline number from Settings; the helpline must be switched on), refresh, sign out. lib/profile.tsx notices a suspension at once (see DECISIONS.md 22 Nov).
- **Notices:** dues_reminder, dues_payment_decided, dues_warning open My Dues (features/notifications/rules.ts, features/push/rules.ts).
- **Tests:** worker 349 (fee.test.ts, dues/rules.test.ts, routing, notifications, push rules).


**Payment screenshot (22 Nov, migration 0073):** the "I have paid" form has a required "Attach screenshot" button (camera or library, re-encoded by the picker; uploaded to dues-proof before the payment is sent; nothing is sent if the upload fails) and six ways to pay: JazzCash, Easypaisa, Bank, SadaPay, NayaPay, Other. Tests: worker 353.


**One due in full (22 Nov, migration 0074):** each due card in My Dues opens src/app/(app)/dues/[id].tsx (hook useDueDetail, rules parseDueDetail): job, where, completed on, quoted, fee, earned, paid and left, an "Open the job" button and the shared payment form (src/components/DuesPayForm.tsx, amount filled in with what is left). Route /dues/<id> is allowed wherever /dues is. Tests: worker 357.


**Where to pay (22 Nov, migration 0075):** src/components/DuesPayTo.tsx shows DHA’s accounts as cards (method, large selectable number, account title) on My Dues and the Suspended screen, with the optional note under them; rules parsePayAccounts and accountName. My Dues is also tidied: the pay card and form show only when something is owed, dues come before the payment history, a due card has an arrow instead of a tap line. Tests: worker 358.

**Search in My Dues (22 Nov, migration 0079):** from 5 cards a search box appears above the lists (SEARCH_FROM, features/dues/rules.ts). It searches ALL the worker's dues and payments in the database, not only the cards on screen (hook useDuesSearch waits 300 ms after the last key; search_my_dues). Words must all match; it looks at job number, title, amount, state (paid, overdue, waived...), date, transaction ID and way of paying. While searching, the lists show the results and a count; "x" clears the box. Tests: worker 359.

**Rejected payment message (22 Nov):** when the newest payment was rejected, My Dues shows a red block at the top: "DHA did not accept your payment", which payment (amount, way of paying, transaction ID), "Reason: ..." (or a line saying no reason was given) and "Please try again" with the pay form below. The rejected card in the history also shows the reason (rules latestRejection; en.ts dues.rejectedTitle, rejectedWhich, rejectedReason, rejectedNoReason, rejectedAgain, reasonLabel). Tests: worker 360, typecheck, lint and the Android export pass. Checked live on the phone.


## Suspended screen: Email Support and Back to Home, crest without a square (25 Nov 2026)

- **Crest:** `assets/images/crest.png` is transparent outside the badge (no dark-green square behind it), 384 px, 238 KB. The app icon and the Android launcher icon keep their green background on purpose.
- **Email Support** (`components/SuspendedScreen.tsx`): an outlined button (`OutlineButton` in `components/AuthForm.tsx`) that opens the phone's mail app to `dhaworks.developments@gmail.com` with the subject "Suspended account" and a message that already holds the worker's phone and the amount owed (`supportMailLink` and `SUPPORT_EMAIL` in `features/dues/rules.ts`, unit tested). With no mail app it shows the address instead. The address is fixed in the app; making it a staff-editable setting needs a migration (next free: 0081), listed in OPEN-QUESTIONS.md.
- **Back to Home:** re-reads the profile. If DHA reopened the account the route gate moves the worker to Home by itself; if it is still suspended a short note says so ("Your account is still suspended. Pay your dues or contact DHA support.").
- Texts are in `i18n/en.ts` under `dues.suspended`. Worker tests 361, typecheck and lint clean, the Android bundle builds. Not yet tried on a phone.
- **Tab bar:** a floating "liquid glass" bar for iPhone was tried by the owner with another tool and reverted on 26 Nov. The original bar stays (white, gold marker, same on iPhone and Android). The tried version is saved as a patch on the owner's PC (see HANDOVER.md, 22 to 26 Nov update). **Update 6 to 7 Dec 2026:** iPhone now uses the native tabs (`_layout.ios.tsx`, Liquid Glass on iOS 26, `minimizeBehavior="onScrollDown"`); Android keeps the designed `TabBar.tsx` in normal layout flow. Because the iPhone bar floats over the list, every tab ScrollView (Home, Open jobs, My jobs, Profile) carries `contentInsetAdjustmentBehavior="automatic"` so the last card and the "Show more" button stay clear of it (dev `7757d80`; guard in `lib/layoutRules.test.ts`). A new tab screen must do the same. **Update 16 Dec 2026 (owner): Liquid Glass turned OFF.** `_layout.ios.tsx` was deleted, so the iPhone uses the same designed `TabBar.tsx` as Android (in layout flow, not floating); the `contentInsetAdjustmentBehavior` props and the iOS-only Profile top padding were removed with it. Guard in `lib/layoutRules.test.ts` (fails if an iOS tab layout or native tabs come back).
- **Dues and the screenshot check:** the worker never sees the automatic check result (`my_dues` is unchanged). The check is off anyway (DECISIONS.md 26 Nov). The worker form still needs the screenshot and the transaction ID, and DHA staff confirm by hand.


## One home for every menu item, Help in the new look, tappable Home photo (26 Nov 2026, Shariq's feedback)

Shariq's five points and what was done (worker tests 366; typecheck, lint and the Android bundle clean; not yet seen on a phone):

1. **Log out in one place.** Sign out now exists only in **Settings** (with its confirm dialog). The Profile menu row is gone.
2. **Help and DHA support in the new look.** `app/(app)/help.tsx` was drawn with its own older header and cards. It now uses the same blocks as the Settings screens (`SettingsTop`, `SectionTitle`, `Card`, `NavRow`). It is the **one place for getting help**: Contact DHA (call the helpline when DHA has approved it, **Message DHA support**, **Email DHA support** to dhaworks.developments@gmail.com with the phone filled in), Common questions (when approved), Problems with a job (Report a problem, My reports).
3. **No item in two places.** Rule: **Profile** = me and my work today (photo and name, this week's cash, rating, jobs done, Available today, My dues, My introduction, a link to Settings). **Settings** = account (Personal, Professional = trade, Service area, Verification), preferences (Notifications including Job reminders, Privacy and sign-in), one **Help and support** row, legal and version, Sign out. Removed from Profile because Settings already has them: the trade sheet (Category), My areas, Help, Sign out. **The Job reminders switch stays on Profile (owner, 26 Nov: "we have to keep this feature")**; it is also in Settings > Notifications with the other four switches (both write the same setting). Removed from Settings: the five overlapping Support rows (Help and FAQ, Verification help, Contact support, Call support, Report a problem), replaced by one row that opens Help and support. A guard test (`lib/menuRules.test.ts`) fails if a duplicate comes back.
4. **How the distance is worked out** (answer to Shariq's question; code in `features/feed/distance.ts`, `useWorkerLocation.ts`): a job carries no coordinates (privacy: before a quote is accepted only the phase and lane are shown), so the distance is an **estimate**. From: the phone's location if the worker allowed it and it is near Karachi (within 40 km of Phase 5), otherwise the worker's own chosen phases. To: the approximate centre of the job's DHA phase. The straight-line (great-circle, haversine) distance is shown with a "~" (for example "~1.2 km", "Near you" under 0.3 km). With phases as the origin, a job in one of the worker's own phases counts as 0 km, otherwise the nearest chosen phase is used. "Newest / Nearest" sorts by it; the "Within 1, 2, 3, 5, 10 km or Any" filter uses it; a job whose distance is unknown is never hidden. Default is Any distance. **Limits:** it is phase-centre to phase-centre, not door to door; the phase centres are approximate (one table in `distance.ts` to correct); it is a straight line, not road distance. A real number would need the job's street or coordinates, which are hidden on purpose until a quote is accepted (a decision for Shariq).
5. **The photo on Home opens the Profile tab.** The round photo beside "Salam, name" is now a button.

- **White spot top right of Introduction (26 Nov):** the Introduction header balanced the back button with a View that reused the white button style, so it showed as a stray white circle. It is now an invisible spacer like every other screen. All other headers were checked (all use an invisible spacer; the remaining small round shapes are real: the bell, the unread dots, the tab marker, the decorative ring on the sign-in header). Guard test in `lib/menuRules.test.ts` fails if a header spacer reuses the button style. Worker tests 367.

## Payment details: the cards under "Your payments" open (26 Nov 2026, migration 0081)

Each card in My Dues > Your payments is now a button (with a "›") that opens `app/(app)/dues/payment/[id].tsx`: the amount and status with a plain sentence for the state; for a payment DHA did not accept, the reason in a red box and a **Pay again** button; the payment (paid with, transaction ID, sent, decided, "recorded at the DHA office" for staff cash); **your screenshot** (your own file in the private bucket through a 10-minute link, tap to see it large; none for staff cash); and **what it paid**: one card per due (job title, code, phase and lane, when completed, "Rs 30 of the Rs 60 fee"), each opening the existing due screen with the full job. A payment that is still waiting shows "Where it would go" and says it goes to the oldest dues first once confirmed; a payment larger than the dues shows how much stays as credit. Data: `my_payment_detail` (docs/DB-API-DESIGN.md, 0081); `features/dues/rules.ts` (`parsePaymentDetail`, `isOwnProofPath`, `paymentNoteKey`, `dateTimeText`), `usePaymentDetail.ts`. Note: a payment is not stored against a job; the list is worked out with the oldest-first rule, so it can change if staff waive a due. Workers never see the automatic screenshot check. Worker tests 373, typecheck, lint and the Android bundle clean. Migration 0081 is on DEV and TEST (DEV 26 Nov, owner OK; checked read-only on the test worker: each payment shows the right dues). Not yet seen on a phone.

## Open jobs controls wrap on large-text phones (28 Nov 2026, committed on dev)

On the Motorola moto g05 with a large system font the Newest/Nearest switch and the distance pill did not fit on one line and the pill ran off the screen. `apps/worker/src/app/(app)/(tabs)/open-jobs.tsx`: the `controls` row now has `flexWrap: 'wrap'`, `columnGap: 10` and `rowGap: 8`, so the pill drops to a second line when needed. No logic changed. Worker typecheck clean, 373 tests pass. Not yet seen on the phone: the phone still has the 20 Nov build; the next EAS development build will include it once the change is committed.
## Arrival time proposed by the worker (29 Nov 2026, migration 0085)

The customer now picks only the day. On the quote form (`app/(app)/job/[id]/quote.tsx`) the worker picks the time they will arrive from **five quick time chips** (9 AM, 11 AM, 2 PM, 4 PM, 6 PM, or five spread over what is left of the day, or inside a window the customer asked for) or **Other time** (hour, minute, AM/PM typed, 8 AM to 9 PM, at least 35 minutes ahead; `components/ArrivalPicker.tsx`, `features/quote/arrival.ts`); the price form cannot be sent without one. A job that already carries a customer-chosen time (posted before this change) keeps working: no time is sent and that time is booked. When the customer asks for another time, a yellow card on the job status screen (`components/TimeRequestCard.tsx`, `features/quote/timeRequest.ts`) lets the worker accept (the exact time, or a time inside the customer window), suggest another time, or decline the job; the quote cannot be changed while a request waits. Only the START time is ever shown (the stored end is a placeholder, start + 1 hour). The one price change is counted separately (`quotes.price_revisions`); `quotes.revision` goes up on every change so the customer can never accept something they did not see. Notices: `time_change_requested` opens the job. Tests: `features/quote/arrival.test.ts`, `timeRequest.test.ts`; database: `supabase/tests/quote_time_flow.test.sql`.

## Overdue jobs, payment cards and Metro notes (29 to 30 Nov 2026, migration 0088)

- **Overdue:** a scheduled job shows an **Overdue** chip on the card and the status screen 2 hours after its agreed time (`isOverdue`, `overdueChip`, OVERDUE_HOURS = 2 in `features/myjobs/rules.ts`; the same fixed number in the customer app). Nothing is stored or closed by a guess. The status screen's overdue card offers **Start job** or **I could not come** (opens the normal cancellation request, staff decide, so DHA fees and disputes are unchanged). Overdue does not block the worker from taking other jobs. The optional auto-close (`visit_auto_close_days`, OFF) closes a never-started scheduled job as expired and sends the `job_closed_no_visit` notice (wording in `features/notifications/rules.ts`); a closed job cannot be quoted again.
- **My Dues payment accounts** are highlighted (`components/DuesPayTo.tsx`: dark green card, gold border, large white number; `dues.tsx`: stronger "Pay these dues" title and a one-line instruction). Owner asked for it 29 Nov (commits 3f6c598, f652de8). Overpayment becomes **credit** and pays the next due at once, so a due can show Paid without a new payment; the label "Paid from your credit" is an open question (OPEN-QUESTIONS 32).
- **Keyboard guard:** `ArrivalPicker` has a text input, so the quote and status screens use `KeyboardAvoidingView` (`lib/keyboardRules.test.ts`, ArrivalPicker allowed in the SHARED set).
- **Bug history:** 0085 added `quotes.price_revisions` without a column grant, so right after quoting the status screen showed "Try again" (fixed by 0087, found by the owner on a phone). Selecting a new `quotes` column in `useJobStatus.ts` always needs a grant and a test as the worker role.
- **The Motorola worker app was the 28 Nov build** until the EAS free plan reset on 1 Dec 2026 (see ENVIRONMENTS.md item 8; builds work again since then). Worker tests 398 on 30 Nov.

## 2 to 3 Dec 2026: arrival at any hour, switches, bill from Scheduled, photos, error screen

- **Arrival time at any hour (0091):** `features/quote/arrival.ts` FIRST_HOUR 0, LAST_HOUR 23: quick times run from 12 AM to 11:30 PM of the customer's chosen day, always at least 35 minutes from now (the database needs 30). When nothing is left that day, the form says so (`quote.arrivalNoSlots`). 12 AM means the start of the chosen day; tonight's midnight belongs to the next day and is refused.
- **Switches really work (0092):** Available today off = Open jobs is empty with "You are not available today" and a button to Profile (`useFeed` reads `worker_details.available_today`); no new-job notices. A notification switch that is off means that kind of notice is not created at all (no push, nothing in the Notifications list). Never-switchable: verification, suspension, reactivation, report warning, busy estimate, dues, time-change request.
- **Material bill from Scheduled (0093):** the Add bill photo card shows on Scheduled and In progress when the accepted quote has materials above Rs 0; each attach or replace notifies the customer (`bill_attached`). Mark complete still needs the bill.
- **Job photos open full size** (`components/JobDetailParts.tsx` `PhotoRow`): tap a photo, swipe between photos, tap anywhere to close.
- **Error screen (3 Dec, audit):** `components/CrashBoundary.tsx` wraps the whole app in `app/_layout.tsx`. A crash while a screen renders shows "Something went wrong" and **Restart** (remounts the app; the session stays). Errors inside button handlers or server calls and crashes in Android's own code are not caught by it. A build without `EXPO_PUBLIC_SUPABASE_URL`/`ANON_KEY` shows `ConfigMissing` ("This app is not set up"). **Test it (development build only):** Settings, tap the Version row 7 times quickly (each tap within 1.5 s); the dev build also shows the error text. Rules and guard tests: `features/crash/rules.ts`, `rules.test.ts`. Production builds never have the crash test (`crashTestAllowed` checks `extra.appVariant`). **16 Dec (owner): Report this problem** on the error screen: an optional note plus the error text and app version go to DHA as a support message (`submit_support_request`, subject "App error report"), which staff see under Worker requests in the admin portal; no migration, the database limits still apply (3 open, 5 a day); signed out it shows the support email instead. `crashReport`/`sendCrashReport` in `features/crash/rules.ts`. Also 16 Dec: push setup is skipped in Expo Go (`isRunningInExpoGo`), where expo-notifications throws on Android.
- **Home cards and Overdue (3 Dec, owner screenshot):** the Home "Today" cards said Scheduled while the job screen said Overdue; Home now uses the shared `StatusChip` + `isOverdue` (2 hours after the agreed time), guarded by a test in `features/myjobs/rules.test.ts`.
- **20 cards per page everywhere (3 Dec, owner):** My jobs (Active, Completed, All), Open jobs, notifications and My reports page 20 at a time; Show more appears only when a 21st card exists (was 10 on My jobs, 30 on All and notifications). Customer app: PR #27 (stacked on #22). Guard in `features/myjobs/rules.test.ts`.
- Worker tests 419 on 3 Dec (424 before the Profile strength removal). The development APK is a standalone build (JS embedded, no dev client): only a new EAS build plus `adb install -r` updates a phone.

## Ratings & reviews, profile strength and "Close my account" (1 Dec 2026, migration 0090)

- **Profile > Ratings and reviews** (`app/(app)/reviews.tsx`, `features/reviews/`): the overall rating, the three category scores, the hire-again percentage and a paged list of reviews (month and year, broad trade, stars). Stars only: no customer name, phone, address, job or comment, and the parser (`parseMyReviews`) copies only the known fields as a second wall. Reads `my_reviews()`.
- **Profile strength: REMOVED on 3 Dec 2026 (owner: "remove this completely").** The card, `features/profile/strength.ts`, its tests and its texts are gone; Profile no longer shows a completeness bar.
- **Settings > Close my account** (`app/(app)/settings/close-account.tsx`, `features/settings/closure.ts`): the request, the waiting state with Withdraw, and DHA's decline reason. When staff approve, the account shows `ClosedScreen` ("Your account is closed", call or email DHA to reopen it) instead of the Suspended screen.

## 5 Dec 2026: overdue, closure reasons and complaints about me (migrations 0098 and 0099)

My jobs has an **Overdue** tab and every overdue visit shows "Overdue by N hours" (then days). The job screen shows why and when a cancelled, expired or auto-closed job closed (`closure_kind`, `closed_at`, `closure_reason`, `closed_by_staff`, `closure_detail` on `worker_jobs`). My reports has a second tab, **About me**, backed by `my_reports_about_me()`. New notice types: `job_expiring` (worker side), `job_overdue`, `report_about_review`, `report_about_closed`; tapping the first two opens the job, the last two open My reports. Pure rules and tests: `features/myjobs/rules.ts`, `features/myreports/about.ts`. Decisions: docs/DECISIONS.md 5 Dec 2026. Not yet tried on a phone.

## 6 Dec 2026: My jobs layout on large-text phones

On a phone with a large system font the four My jobs tabs wrapped ("Complet / ed") and "Overdue by N days" ran off the card. The tab labels are now one line that shrinks a little (`adjustsFontSizeToFit`, `minimumFontScale` 0.75; each tab has equal width and 4 px padding) and the visit row of a card wraps (`flexWrap`, labels `flexShrink: 1`). Files: `(tabs)/my-jobs.tsx`, `components/MyJobParts.tsx`. Not yet seen on a phone (needs a new build).

## HQ visit notice (9 Dec 2026, migration 0115)

When DHA staff book or move an applicant's HQ visit, the worker gets the notice `hq_visit_scheduled` ("Your DHA office visit is booked / was moved", "Please come to the DHA office <day>, <time>."; `features/notifications/rules.ts`, `i18n/en.ts`). It carries the time only, never the staff note, and no notification switch can turn it off. The push wording is in `send-push` (deployed on DEV 9 Dec); the in-app text needs a new worker build. An approved worker sent back to verification gets the existing "Please visit the DHA office" notice with the staff reason.

## Overdue visit: ways to manage it (11 Dec 2026)

An overdue visit (agreed time passed by more than 2 hours) stays an active job: nothing expires or cancels it, only the admin rule `visit_auto_close_days` (default 0 = never, maximum 30; pending cancellation requests and open reports are protected) or a staff decision can close it. Written description of the owner's expectation checked against the app: it was already built (Overdue tab, red chip, "Overdue by N hours/days", Call customer, Start job, "I could not come" = the normal cancellation request). Added on 11 Dec: (1) the red box on the job screen now has **Call customer** and **Contact DHA support** next to "I could not come"; (2) an overdue card in the My jobs list has the same two buttons (the card still opens the job; no other card has buttons); (3) the **Overdue tab showed a number** when it was above 0 ("Overdue 2"); **reversed on 12 Dec by the owner: the tab shows only the word** (`tabLabel` removed in `ac9d830`). Guards: `lib/layoutRules.test.ts`, `features/myjobs/rules.test.ts`. **Not built, and not going to be (owner, relaying Shariq, 11 Dec): agreeing a new visit time after acceptance.** Shariq said the customer can simply replace the worker or cancel, so a rescheduling flow is out of scope; the worker calls the customer, contacts DHA support, or requests cancellation. Needs a new worker build to reach a phone.

Colours used by these buttons (11 Dec 2026): Call customer = mint `#DCEBE2` fill with `greenDark` text; Contact DHA support = white with a green `#0E5A3A` border; the overdue chip and box = the Declined red (`#FADCDA` on `#99191A`). No new colour was added. The palette picture and the usage facts (gold is accent only, `greenMid` unused) are in docs/UI-UX.md section 3 and `docs/images/`.

## New colours and Privacy screen (12 and 13 Dec 2026)

Owner: navy, white and sky blue instead of green and gold (`016eaec`, `ac9d830`). The token names in `src/theme/colors.ts` are unchanged (`green` now holds navy `#0B3A73`, `gold` holds sky blue `#A9CDF6`); new tokens are `selected` and `onSelected` (sky blue with dark text, for selected and step states) and `star` (amber `#C77700`). Call and Cancel are outlined buttons, and the banner uses a gradient with italics. Layout, rules and images are unchanged. The Overdue tab shows only the word (owner, 12 Dec). Privacy and security no longer lists the signed-in phones or offers "Sign out the other phones" (owner, 13 Dec, `4831863`; no migration). None of this is on a phone yet: it needs an EAS build and `adb install -r`, only when the owner asks. Values: docs/UI-UX.md section 3.

## Sign-in gradient and italic text (13 Dec 2026, no migration)

13 Dec 2026 (worker app session): the worker sign-in header has a diagonal navy gradient (`react-native-svg`, `viewBox 0 0 1 1`, `#2D6FB8` to `#0F4686` to `#072A55`; the first version with percent sizes left a cut-off block on iOS and was fixed in `f0ce74c`), the headline and the line under it are italic (`extraboldItalic`, new `regularItalic` = `PlusJakartaSans_400Regular_Italic` loaded in `_layout.tsx`), and the Open jobs and My jobs page titles, the Home greeting and the Profile name are `extraboldItalic` (owner said yes to all of them). Commits `df2e66d` and `f0ce74c` (gradient, headline, font) were pushed to `dev`; the page titles, the docs and this note were committed and pushed afterwards (see git log). No migration (next free 0117); worker 451 tests, typecheck clean; NOT seen on a phone, needs an EAS build.

Files: `src/components/AuthHero.tsx` (`HeroGradient`, headline and body styles), `src/app/_layout.tsx` (font list), `src/theme/typography.ts` (`regularItalic`), `src/app/(app)/(tabs)/open-jobs.tsx` and `my-jobs.tsx` (`title` style). Open observation: in one owner screenshot the phone-number placeholder looked letter-spaced; `AuthForm.tsx` was not changed and it is probably a reload glitch, to be rechecked after the next build.

## My jobs card: overdue on the date line (16 Dec 2026, no migration)

The owner moved "Overdue by N days" (screenshots from the iPhone): first under the price (`29a3a07`), then, final, to the **bottom-right corner of the date line** (`5c66b6e`): `visitRow` is a wrapping row, the date (`visitDate`, `flexShrink: 1`) on the left and the red phrase (`overdueText`, `marginLeft: 'auto'`, non-breaking spaces) on the right; when both do not fit, the phrase moves to the next line and stays right-aligned. Nothing sits under the price any more. Guard: `lib/layoutRules.test.ts` (fails on the previous layout). Needs a new build (EAS free quota used up until 1 Jan 2027) or an Expo reload.

## Audit fixes: upload limits, report limits, crash logging, offline bar (18 and 19 Dec 2026)

Owner: "start auditing the worker app and find weaknesses", then "start fixing critical issues"; each migration was applied on DEV on the owner's yes.

- **Upload limits per 30 days (0124):** the per-user caps now count files of the last 30 days instead of every file ever uploaded (payment screenshots and filed bills can never be deleted). A failed profile-photo save deletes the photo it just uploaded: `PhotoClient.remove?` in `src/features/settings/photo.ts`, wired in `app/(app)/settings/personal.tsx`.
- **Report limits (0125):** at most 3 open reports per person per job (unsafe reports are outside this limit) and 10 reports a day. Messages `report.errors.tooManyOpen` and `report.errors.tooManyToday` in `src/i18n/en.ts`, mapped in `src/features/report/rules.ts`.
- **Crash logging into our own table (0126, no third party):** `src/lib/errorLog.ts` (`installGlobalErrorLogger` in `app/_layout.tsx`, `reportError` from `components/CrashBoundary.tsx`, `setCurrentRoute` and `sendPendingError` in the ProfileGate of `app/(app)/_layout.tsx`) and the pure `src/features/crash/log.ts` (message 500, stack 4000, 20 per app session; a fatal error is stored in SecureStore under `dw_pending_error` with the stack cut to 1000 and sent at the next signed-in start). Nothing is sent while `__DEV__` is true. Staff read the rows through `admin_client_errors`; there is no portal page yet.
- **Offline bar (no migration):** `@react-native-community/netinfo` 12.0.1. `src/lib/network.ts` keeps one NetInfo subscription and exports `useOffline()` (shows after `SHOW_AFTER_MS` 1500), `onReconnect(cb)` and `useReconnectWhileFocused(cb)`; `src/features/network/rules.ts` (`isOffline` is true only when `isConnected` or `isInternetReachable` is exactly false). `components/OfflineBanner.tsx` is mounted after `ToastHost` in `app/_layout.tsx` (absolute, `pointerEvents="none"`, `accessibilityRole="alert"`, text `offline.banner`). `usePaged`, `useLiveRefresh` and the profile provider reload when the connection returns. No offline queue and no per-button offline check.
- **Checks:** 469 worker tests (new: `features/crash/log.test.ts` 6, `features/network/rules.test.ts` 4, photo 2, report 2), typecheck and lint clean, Android export OK. All of it needs a new EAS build; nothing was seen on a phone.
- **Not changed then:** sign-out scope (this phone only since 22 Dec, see the last section); moderate npm advisories in build tools.

## 20 Dec 2026: 404 screen (no migration)

`src/app/+not-found.tsx` shows `components/NotFoundScreen.tsx` for any address that matches no screen: crest and wordmark, navy "404" with a house in the zero, "We can't find that page", **Go to Home** (`/`, which redirects to Home or sign-in) and **Go Back** (`router.back()`, or Home when it cannot), footer, corner circles. Words are in `en.ts` (`notFound.*`); the choice back or home is `features/notfound/rules.ts` with a test; the page list is the shared `<Scroll>` (16 Dec guard). Only the two big digits ignore the phone font scale. Dev `ad3f87c`; worker tests 473; Android bundle exports. Seen in a web render at 390 and 320 px; not on a phone (needs an EAS build). A web-render lesson: an absolutely placed SVG gradient paints over a plain sibling icon, so the button's icon and label sit in their own View with `zIndex: 1`.

**How to test the 404 screen (20 Dec):** (1) browser: `cd apps/worker && npx expo start --web`, open `http://localhost:8081/anything-here`, narrow the window to phone width; (2) Expo Go on a phone on the same Wi-Fi: `npx expo start --go --lan --port 8081` then Enter URL manually `exp://<PC Wi-Fi IPv4>:8081/--/anything-here` (first load about a minute; uses DEV data; Expo Go on iPhone is untested for this app); expect Go to Home to land on sign-in or Home and Go Back to do the same when there is nothing behind it; (3) an installed build: `adb shell am start -a android.intent.action.VIEW -d "dhaworksworkerdev://anything-here"` (scheme `dhaworksworker` in production, `dhaworksworkerdev` in the dev variant), but only a build made after `ad3f87c` has the screen (the 7 Dec Moto build shows Expo Router's default "Unmatched Route"). Stop Metro afterwards (`taskkill //PID <pid>`; find it with `netstat -ano | grep :8081`).

## 22 Dec 2026: hardening (no migration, `dev` `e117d54`, needs a new EAS build)

| Part | File | What it does |
|---|---|---|
| Saved session | `lib/chunkedStorage.ts` | writes to slot a or b, then moves `<key>.active`; reads the old layout when there is no pointer; one operation at a time per key |
| Double tap | `lib/useActionLock.ts` | `run(action)` gives `undefined` when an action is already running and always unlocks |
| Sign out | `lib/signOut.ts`, `endSession.ts`, `timeoutFetch.ts` | this phone only unless `scope: 'global'`; push token first; always ends signed out |
| Order of answers | `lib/newest.ts`, `lib/useKeyedLoad.ts` | a slow old answer never replaces a newer one, or lands under another id; if the newest request fails, an older one that succeeds is still shown |
| Network errors | `lib/networkError.ts`, `lib/failureText.ts` | one check for every form; adds "What you entered is still here." |
| Change quote | `features/quote/changeQuote.ts`, `useChangeQuote.ts` | why a quote cannot be changed, and "Try again" when that can help |
| Bill | `features/myjobs/actions.ts` (`fileBill`) | removes the upload after any failure; "Try again" sends the same photo |
| Dues | `features/dues/rules.ts` (`sendPayment`) | hands back `uploadedPath`, so a retry uses the same screenshot file |
| Voice introduction | `features/work/voice.ts`, `voiceStorage.ts` | removes a recording that could not be saved, never one the profile uses; a retry reuses the uploaded file |
| Hook tests | `testing/hooks.ts` | runs a real hook with a small stand-in for React (tests only) |

**Checks:** 538 tests (478 before); the lock is on every form that sends something, types, lint, Android bundle. **To check on a phone:**

1. Install over the current app: still signed in.
2. Sign out in flight mode; with two phones on one account only that phone signs out.
3. Send a bill with the internet off, turn it on, tap "Try again".
4. Double-tap Start job, Send quote, Record cash and Send payment.
5. Fail a quote and a dues payment offline: the typed text stays.
6. Sign in, change a Settings form and send a document: each works as before.
7. Save a new voice introduction, also once with the internet off and then again.

## 23 Dec 2026: message for paused quotes

If the switch of migration 0142 is ever turned on, a refused quote says "New quotes are paused because of overdue DHA dues. Open My Dues to see what to pay, or if DHA is still checking your payment. Jobs you already have are not affected." (`features/quote/submit.ts`). With migration 0143 the app also asks first (`features/quote/useQuotePause.ts`): the price form is replaced by "New quotes are paused" with a button to My Dues, and My Dues shows a banner. Which text stands there is decided only by `duesNotice()` (`features/dues/rules.ts`): when a waiting payment covers the overdue amount it says "DHA is checking your payment. You do not need to pay again." If the question fails, the form opens and the database still refuses. Needs a new EAS build; older builds show the general error. Not seen on a phone.

## 23 Dec 2026: rules after the database audit (needs a new EAS build)

- **Job screen:** while a request to cancel made by the customer waits, Start job, Mark complete and Record cash are switched off (`waitsForStaff` in `features/cancel/rules.ts`). The worker's own request blocks nothing; going on with the job takes it back, and the text says so.
- **Quote form:** own messages for "too many quotes waiting" and "you already sent a quote on this job".
- **Customer details:** when phone, plot and floor are hidden (7 days after the job), the page says why (`contactHidden` in `features/job/detail.ts`).
- **My Dues:** a waived due that was partly paid says that the paid part stays paid.
- An installed older version keeps working: it shows its general message for the new refusals.
- **To check on a phone:** the three switched-off buttons, the hidden contact text, and a quote sent again after the connection was lost.
