# Full end-to-end test checklist: worker app, customer app, admin portal

Written 3 Dec 2026 (production-readiness audit), parts 3.6 and 3.7 updated 23 Dec 2026. **Not run yet.** Run it in one planned session of about 2 to 3 hours. Tick each box. Write down anything that differs from "Expect" with a screenshot: that is a bug.
Everything uses the hosted DEV project with fake data. Never use a real CNIC, real phone number or real money.

## 0. Before you start

**Devices**
- [ ] Moto (ZY32LMKVK3), plugged in and unlocked: **worker app** (`pk.dhaworks.worker.dev`), the newest EAS build installed.
- [ ] Emulator (Pixel_9_Pro): **customer app** (`com.dhaworks.customer.dev`, the dev one, NOT the old `com.dhaworks.customer`) from the local test build. Start it with the Android Studio device manager.
- [ ] A PC browser tab with the admin portal: https://dhaworks-admin-portal.vercel.app (staff email, password, emailed code).
- [ ] Both phones on the internet (Wi-Fi), notifications allowed for both apps, the Moto in normal (not battery-saver) mode.
- [ ] Moto display settings noted: font scale 1.3 (large text). Good for the large-text test in part 8.

**Accounts**
- [ ] Worker: SYED ABDULLAH ALI (approved, trade matching the job you will post, area includes the customer's DHA phase). Available today = ON, all notification switches ON, Job reminders ON.
- [ ] Customer: an approved resident test account signed in on the emulator (same DHA phase as the worker's area).
- [ ] Admin: a staff account you can sign in with.
- [ ] Second worker (any other approved test worker, optional) for the "job went to another worker" step.

**Tell me before you start** which job code you create, so I can read the database in parallel (notices, events, dues) while you tap.

## 1. Sign in and first look (both apps)

Worker app
- [ ] Open the app: no white screen, no "This app is not set up". Home shows "Salam, <first name>", the date is today.
- [ ] Profile shows the Worker ID (W-xxxx), **no Profile strength card**, Available today, Job reminders, My dues, Ratings and reviews, Introduction, Settings.
- [ ] Settings opens; sign out and sign in again with the phone code works (then you are back on Home).

Customer app
- [ ] Open the app: Home, then My jobs tab opens without an error.
- [ ] Settings page: account, notifications, privacy, help, legal rows open.

## 2. The main journey (the happy path)

### 2.1 Customer posts a job
- [ ] Customer: Post a job. Pick a category that the worker has, enter a title and description, add 1 to 3 photos, optionally a voice note. Pick **only the day: today** (the form has no time).
- [ ] Expect: job appears in My jobs > Active as **Open** with a code DW-xxxx. Write the code down: ______
- [ ] Customer sees no worker name and no quote yet.

### 2.2 Worker sees it and quotes
- [ ] Worker (Moto): a push "New Job Available" arrives (lock the phone first to test the real push). Time: ______
- [ ] Open jobs shows the job once (no duplicate). The job card shows title, category, day, photos.
- [ ] Tap a photo: it opens **full size**, swipe between photos, tap to close.
- [ ] Open the job: the customer's name, phone and plot are **hidden** (privacy rule before acceptance).
- [ ] Quote form: enter labour and **materials above 0** (so the bill step can be tested), pick the **arrival time**: expect quick times that are at least 30 minutes from now, and "Other time" accepts any minute up to 11:59 PM today. Try a time under 30 minutes from now: expect a clear refusal.
- [ ] "What you get" card shows DHA's share if the fee is on (DEV test setting); the customer must never see it.
- [ ] Send the quote. Expect: job becomes Quoted for you; the card disappears from Open jobs for other workers.

### 2.3 Customer gets the quote and accepts
- [ ] Customer (emulator): notice "quoted" arrives (push and in Notifications). Open it.
- [ ] Quote details: worker name, price (labour, materials, total), **arrival time (start only)**, worker profile with rating.
- [ ] If you want the busy test later, do it in part 3; for now **Accept the quote**.
- [ ] Expect: job status Scheduled; "Contact worker" and Call appear; the quote's visit line shows the day and start time.

### 2.4 Worker, Scheduled
- [ ] Worker: push "Your quote was accepted". The job is in My jobs > Active as **Scheduled**, and on Home under Today (if the day is today).
- [ ] The customer's name, phone and plot are now **visible**.
- [ ] **Add bill photo** card is visible while the job is Scheduled (quote has materials). Attach a bill photo.
- [ ] Customer: push/notice "added the material bill"; the quote details show the bill photo (open it). Replace the bill: the customer gets a second notice.
- [ ] Worker: Call button opens the dialler. Customer: Contact worker works.
- [ ] Home card chip and the job screen **agree**: both say Scheduled (before 2 hours past the visit time).

### 2.5 Start, work, complete
- [ ] Worker: Start job. Customer gets "Work started by <worker>". Both apps show **In progress**.
- [ ] Worker: Mark complete. If no bill was attached (materials above 0): expect the "Bill not attached yet" pop-up. With the bill attached: completes.
- [ ] Customer: notice "Work completed". The job moves to the cash step.

### 2.6 Cash and review
- [ ] Worker: "Collect cash and acknowledge" notice. Record the cash amount received.
- [ ] Customer: "Confirm the cash you paid" notice; enter the amount paid. Expect: if the two amounts match the job closes as cash collected; if they differ, the app shows what the rule says (note it).
- [ ] Customer: "Rate your experience" notice, leave a rating (the three scores, hire again, comment).
- [ ] Worker: Profile > Ratings and reviews shows the new stars (no customer name). Rating on Profile updates. Cash this week and Jobs done on Profile go up.
- [ ] Worker: **My Dues** shows a new due for the job (DEV fee is on). Open it: the due card opens the job behind it.

### 2.7 Admin sees the same job
- [ ] Admin portal: Dashboard counts moved. Jobs list > open DW-xxxx: status, quote, **visit line shows only the start time**, material bill photo, cash amounts, rating, event history in order.
- [ ] Worker profile page in admin: the job, rating, and the Dues tab show the due.
- [ ] Audit log has your admin sign-in.

## 3. Branches of the job flow (run each at least once)

### 3.1 Customer asks for another time
- [ ] Post a second job, worker quotes. Customer: **Ask for another time** (exact time and "window" both). Worker gets "The customer asked for another time".
- [ ] Worker: accept / suggest another / decline each once (use three jobs if needed). Customer gets the matching notice. After the maximum rounds the button stops working with a clear message.
- [ ] A window must end the same day before 11 PM: try one past midnight and expect a refusal.

### 3.2 Busy worker
- [ ] Worker has a job **In progress**. A new customer job is quoted by the same worker with a visit within 6 hours: worker gets the popup "Tell the customer how long you need" and types minutes.
- [ ] Customer's quote shows "the worker is on another job, about N minutes". The customer can wait, reject or replace the worker.
- [ ] Rule check: worker taps **Start job** on a job for a **different customer or day** while one is In progress: expect the red refusal (this is the rule, not a bug). Same customer and same day is allowed.
- [ ] Do not answer the popup for 30 minutes: expect "Your quote was withdrawn" and the job open again.

### 3.3 Job goes to another worker / replace worker
- [ ] Two workers quote the same job. Customer accepts one. The other gets "Job went to another worker".
- [ ] Customer replaces the accepted worker before the work starts: the worker gets the notice, the job is open again.

### 3.4 Cancel
- [ ] Customer asks to cancel a Scheduled job: worker gets "Cancellation requested"; worker declines once, accepts once. Notices match.
- [ ] Worker "I could not come" (cancellation request): customer gets the notice and the correct state.

### 3.5 Overdue and "did not come"
- [ ] A Scheduled job whose visit was more than 2 hours ago: the **Home card, the My jobs card and the job screen all say Overdue**. Worker sees "Start job" and "I could not come". Customer sees "Worker did not come" (report).
- [ ] Open a job that nobody takes: after 24 hours it expires (notice to the customer). If you cannot wait, ask me to check the cron.

### 3.6 Reports and safety
- [ ] Customer and worker each open Report a problem and send one (with a photo). Each sees it in My reports.
- [ ] Admin: the report appears in the queue; mark it In review (both people get the notice), then resolve with "Warn" (the warned person gets a staff notice; the other person is told only "action taken").
- [ ] Worker app: "I feel unsafe" shows the helpline number 1092.
- [ ] Customer app with pull request #35: once a worker is booked, "I feel unsafe" offers "Call 1092 and alert DHA" and "Alert DHA only". Try **only** the second one (the first really dials 1092). Expect a note that DHA was alerted.
- [ ] Admin: that report is at the top of Reports, and its page says "Do not phone the customer first. They may not be able to talk."

### 3.7 Worker rules of 23 Dec 2026 (needs a worker build from January 2027)
- [ ] The customer asks to cancel an accepted job: on the worker's job page Start, Complete and Record cash are switched off with a reason, until staff decide.
- [ ] The worker asks to cancel and then starts the job: the request is taken back.
- [ ] A sixth quote while five wait: refused with a clear message.
- [ ] A job finished more than 7 days ago: the customer's phone, plot and floor are hidden and the page says why.
- [ ] A due that was partly paid is waived by staff: My Dues says the paid part stays paid.
- [ ] A job completed without recorded cash: after 3 days the fee is in My Dues and the worker has a notice.
- [ ] Flight mode: the offline bar appears; after reconnecting the screen reloads by itself.
- [ ] Sign out on one phone: the other phone stays signed in.

## 4. Worker switches and settings (each must really work)

- [ ] Profile > **Available today OFF**: Open jobs becomes "You are not available today" with a button to Profile; a new customer job posted now sends **no** push and **no** notice to this worker. Switch ON: the job appears again (pull to refresh).
- [ ] Settings > Notifications: switch **New jobs** off, post a job: no push, nothing in the Notifications list. Switch on, post another: it arrives.
- [ ] Same for **Job updates**, **Announcements**, **Report updates** (one test each).
- [ ] **Job reminders** ON: schedule a job about 70 minutes ahead; the "Visit in one hour" push arrives about an hour before. OFF: no reminder.
- [ ] Never-switchable notices still arrive with every switch off: verification decision, suspension, report warning, dues reminder.
- [ ] Customer Settings > Notifications: each switch stops that push (job updates, quotes, completed, reminders, announcements).

## 5. Account areas

Worker
- [ ] Settings > Personal information: change the name; change the sign-in phone (a code goes to the new number, then the number changes).
- [ ] Professional (trades), Service area (phases), Verification status, Documents (update request), My phones (sign out of another phone), Help and support (call, message, email, FAQ, report).
- [ ] Introduction: about text, experience years, voice introduction; save and reopen.
- [ ] **Close my account**: open the screen and read it; do NOT submit with the real test worker unless you want it closed (use a spare worker): after submit the app shows the waiting state; admin Account closures shows the request; decline once and approve once with another spare account; a worker with an active job cannot close.

Customer
- [ ] Customer details, worker profile screen (same layout as the worker's Customer details), Notifications list, My reports.

## 6. Lists and paging (20 per page)

- [ ] Post or use data so one tab has **exactly 20** cards: no "Show more". With **21**: 20 shown, then Show more, then the 21st appears. Check My jobs **Active, Completed and All** in both apps, and Open jobs in the worker app.
- [ ] Pull to refresh keeps the cards you opened.

## 7. Admin portal (everything the staff do around this journey)

- [ ] Sign in: password, Turnstile, emailed six-digit code. Wrong code is refused. Sign-out works; Forgot password page opens.
- [ ] Dashboard: periods switch, priorities, stages, recent activity match what you just did.
- [ ] People: search by W- and R- code; open the worker and the customer; Account closures page.
- [ ] Verification queue: approve / ask for changes / visit HQ / reject one test applicant; the applicant gets the matching notice.
- [ ] Dues: pending payment shown, confirm one, reject one with a reason (worker sees the reason), waive one, office cash, warn the worker (the worker receives the warning).
- [ ] Reports queue (see 3.6), Worker requests (support / document updates), Reviews list (no Review text column).
- [ ] Settings: change one rule (for example a job rule), save, reload: it stuck; change it back. Audit log shows the change and the staff name.
- [ ] Sessions: sign out other admins works. Nothing in the portal shows a customer's phone before a quote is accepted.

## 8. Hard cases (both apps)

- [ ] **Error screen (worker, dev build):** Settings, tap Version 7 times fast: "Something went wrong" with the error text; tap Restart: back on Home, still signed in.
- [ ] **Permissions denied:** deny camera when attaching a photo, deny the microphone for a voice note, deny notifications in system settings: the app explains and does not crash; allowing again works.
- [ ] **Flight mode:** open the app offline; a retry button or message shows, not a white screen; reconnect and retry works. Send a quote on a slow connection (turn Wi-Fi off mid-send): no duplicate quote after reconnect.
- [ ] **Expired session:** in admin (or by me through the database) sign the test worker out everywhere; the app returns to the sign-in screen cleanly.
- [ ] **App killed mid-upload:** start uploading a bill photo, force-close the app, reopen: no broken bill is saved; attach again works.
- [ ] **Large text:** Moto at font 1.3 (already set): check Home, Open jobs, quote form, job screen, Profile, Settings for cut-off text or buttons off screen.
- [ ] **Back button and rotation** on the quote form and the job screen: nothing lost, no crash.
- [ ] **Two phones, one account** (worker signed in on the emulator and the Moto): notices arrive on both; "My phones" lists both; sign out of one keeps the other.

## 9. Final checks

- [ ] No unexpected red errors anywhere in this session. List every screen that showed "Try again": ______
- [ ] I (Claude) read the database after the session: every notice has `push_sent_at`, no duplicates, the job event history is in order, dues and cash amounts match, cron jobs still succeed, no test data to clean up.
- [ ] Bugs found go into docs/OPEN-QUESTIONS.md or are fixed the same day; update docs/MVP-READINESS.md (3 Dec section) to tick the E2E items.

## Result

| Part | Passed | Notes |
|---|---|---|
| 1 Sign in | | |
| 2 Main journey | | |
| 3 Branches | | |
| 4 Switches | | |
| 5 Account areas | | |
| 6 Paging | | |
| 7 Admin | | |
| 8 Hard cases | | |
