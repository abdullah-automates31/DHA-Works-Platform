# AGENTS.md

DHA Works is a home-services marketplace for DHA Karachi. Backend first: Supabase/Postgres with RLS and RPCs.

## Layout

- **The worker app is not here any more (29 Dec 2026):** it has its own private repository `abdullah-automates31/DHAWorks-Worker`, folder `C:\Users\Abdullah Ali\DHA Works - Worker` (Expo SDK 58 / Expo Router / RN 0.88 / TypeScript, Android first). `apps/worker` is an old copy: do not change it, build from it or test it.
- `apps/admin`: Next.js 16.4.5 portal, the copy kept in step; the live one is `C:\Users\Abdullah Ali\DHA Works - Admin Portal` (`abdullah-automates31/DHAWorks-AdminPortal`), deployed on Vercel.
- `supabase/`: migrations, Edge Functions (`send-push`, `admin-2fa`, `admin-password-reset`, `admin-signin-ticket`, `storage-cleanup`), pgTAP tests, DEV seed scripts.
- `packages/supabase/database.types.ts`: generated from the DB; never hand-edit.
- `services/screenshot-reader`: Python dues-screenshot OCR; built but OFF by decision.
- `scripts/`: hosted pgTAP runner, attack drills, safety guards.
- `docs/`: product and DB docs; source of truth.
- The customer app is **not here**: Shariq Khan's Kotlin repo `ShariqKhan96/DHAWorks-Customer`. Open branches/PRs only, never push its `main`, and do not scaffold one here. UI reference: `C:\Users\Abdullah Ali\DHA-Works-UI\` (`SPEC.md`, screenshots; ignore `.dc.html`).

## Read first

- `docs/PROJECT-OVERVIEW.md`, then `docs/HANDOVER.md` section 0, `docs/WORKER-APP.md`, `docs/ADMIN-PORTAL.md`.
- `docs/DECISIONS.md` wins conflicts; `docs/DB-API-DESIGN.md` is the DB/API spec.
- `CLAUDE.md` is a dated session log, newest first; only its first bullets are current. Status prose and counts drift (`docs/TESTING.md`, older HANDOVER blocks): trust migrations, scripts and actual test output.
- Before Next.js work read `apps/admin/AGENTS.md`: Next 16.4.5 differs from training data; guides are in `node_modules/next/dist/docs/`. `next dev` re-adds that file; keep it.

## Commands

Root is npm workspaces (npm only, no pnpm/Turborepo). There is no repo-wide test task; run the checks for what you touched.

| Area | Commands |
| --- | --- |
| Worker (in `DHA Works - Worker`) | `npm run typecheck` -> `npm run lint` -> `npm test` |
| Admin | `npm run admin:typecheck` -> `npm run admin:lint` -> `npm run admin:test` -> `npm run admin:build` |
| One test file | `node --test src/features/quote/rules.test.ts` in `DHA Works - Worker` (same pattern for `apps/admin` here) |

- App unit tests are `node --test` with `*.test.ts`, not Jest/Vitest (CI uses Node 22; `npm install` at the root once).
- Admin dev: `npm run admin` (port 3000); `apps/admin/.env.local` points at hosted DEV.
- Worker dev: `.env` in `DHA Works - Worker` points at hosted DEV; the user starts `npx expo start --lan` themselves. Don't start Metro unprompted.
- Worker phone builds: the dev APK is standalone (no dev client/Metro); build with `npx eas-cli build --profile development --platform android --non-interactive --no-wait` from `DHA Works - Worker`, then `adb install -r`. Do not retry local Android release builds: the space in the Windows user folder breaks the NDK/CMake paths.
- Other checks: `npx expo export --platform ios` (or `android`) from `DHA Works - Worker`; `deno test` + `deno lint` in each function (`send-push` also `deno fmt --check`); `pip install -r requirements-dev.txt` then `python -m pytest -q` in `services/screenshot-reader`.
- Guards: `npm run safety:supabase`, `npm run safety:test`, `npm run safety:prod-ready`.
- Windows/PowerShell: paths contain a space; quote them. `.sh` scripts need Git Bash: `& "C:\Program Files\Git\bin\bash.exe" <script>`. Use the Write tool for scratch files instead of PowerShell heredocs.

## Database tests without Docker

- **No Docker and no local Supabase stack** (owner, 20 Nov 2026). Do not start Docker Desktop, `supabase start`, or `npm run db:local`. CI's database job uses an ephemeral stack in the GitHub runner only.
- pgTAP: `node scripts/test-db-hosted.cjs [--push] [--reset] [--only name] [--list] [--no-tests]`. It uses hosted TEST `bqjzzjhwcxvomcabpyfm` linked in `C:/Users/Abdullah Ali/dha-works-testdb`; never link this repo to TEST. `--reset` wipes TEST; tests expect empty tables. Do not use `supabase db reset --linked`.
- Write pgTAP as the app role (worker/resident/admin), not the owner; a green test as owner can hide RLS/grant holes.
- Attack drills: `node scripts/challenge-admin-reset-local.cjs --hosted`, `challenge-admin-session-local.cjs --hosted`, `challenge-busy-worker-local.cjs --hosted`. Reset TEST before each.

## Database changes

- Business rules live in the DB: state-machine RPCs, RLS, server-computed quote totals. Apps call RPCs; never reimplement transitions or totals client-side.
- New files only in `supabase/migrations`; never edit an applied migration or hand-edit DEV/TEST. Names are timestamped (`YYYYMMDDHHMMSS_slug.sql`), **not** 4-digit numbers even though comments say e.g. "0117"; choose a timestamp after the newest file.
- Check applied state with `supabase migration list --linked` (read-only). Push to DEV only when the user asks in the current task: branch `dev`, ref `xiozwoocisesgmegewww`, and `supabase db push --dry-run` listing only expected migrations (if it lists more, push from a clean worktree: `docs/ENVIRONMENTS.md`, 22 Dec). Never push `main`; no production project exists. Never deploy functions or set secrets unless asked.
- After schema changes regenerate types from Git Bash: `supabase gen types typescript --linked > packages/supabase/database.types.ts`. PowerShell 5.1 `>` writes UTF-16 and corrupts the file.
- Grants are least privilege: since 0015 new tables/views get no app-role privileges; grant exactly what each migration needs. `quotes`, `jobs` and `cancellation_requests` have column-level grants, so every new column there needs its own `grant select (...)` and a line in `privilege_guard.test.sql`. A new sequence gets no app-role rights either (0138). Never grant TRUNCATE/REFERENCES/TRIGGER/MAINTAIN; never give app roles `device_tokens` or write access to `notifications`.
- Rules a new migration must follow (each one has a pgTAP file that fails otherwise, or a bug behind it):
  - a new `job_events` type is hidden from the other person until it is added to the policy, and never carries the DHA fee; a setting about the fee goes into `public.is_fee_setting()` (customers must never read the fee);
  - a storage policy starts from the file path (`can_read_job_media()`); a new column that stores a file path goes into `private.storage_path_refs()`, or the cleanup sees its files as unused;
  - a function that changes a worker's dues or payments takes the lock `dues:<worker>` before it reads them; a setting an admin edits is saved with the value the page showed (`p_expected`);
  - anything that counts the 24-hour expiry reads `coalesce(open_since, posted_at)`; never renew `posted_at`;
  - a number added to Analytics Overview goes into `private.analytics_day_metrics` and `analytics_rollup.test.sql`; a dashboard period is defined only in `private.dashboard_window()`.
- pgTAP: never a bare `select` that prints "ok" (CI counts it as a test).
- The 0010 read views are security-definer and filter on `auth.uid()`; the Supabase advisor warning is expected.
- `supabase/dev/` holds fake seeds. `hosted_dev_*.sql` are DEV SQL Editor only (add jobs, never users/auth). Do not run other seeds on hosted projects except the attack drills that seed TEST.
- Config changes only via `npm run supabase:config-push -- <dev|production>` (check-only; add `--run` to push). Never raw `supabase config push`. On DEV, auth providers and rate limits are dashboard-managed. CLI is pinned to 2.109.1.

## Product and security rules

- Claim-and-lock is current: worker `accept_job` -> `quoted` (locked, leaves the feed); customer `accept_quote` -> `scheduled` (customer time, cash amount set), `reject_quote` ("Replace worker"; reopens, worker excluded) or `cancel_job`. `replace_worker` after acceptance reopens and excludes the old worker; no re-quote. `express_interest`/`submit_quote` are unused by the apps. A worker has at most 5 unanswered quotes, and a withdrawn quote cannot be sent again. No customer counter-offer (worker may revise a quote once before acceptance) and no rescheduling after acceptance; customer sees the worker's phone while a quote waits (`sent` on a `quoted` job).
- Cash is worker-only: `record_cash_worker` is write-once and closes as `cash_collected`; `confirm_cash_resident` refuses. If no cash was recorded, the DHA fee is charged 3 days after completion (0146). A rating below 3 files a `poor_work` report. If the accepted quote has materials > 0, `complete_job` requires a material bill; a filed bill cannot be deleted.
- Unsafe reports: the customer app can send one without a call ("Alert DHA only", customer pull request #35). The portal recognises it by its sentence (`isQuietAlert` in `apps/admin/src/features/reports/rules.ts`; the sentence is `unsafe_report_alert_only` in the customer app's `strings.xml`): change both together. Such a case must never tell staff to phone the customer first.
- Privacy: before acceptance never expose resident name, phone, plot or address; after it, the worker sees phone, plot and floor only while active and until 7 days after the job (`worker_sees_contact()`). Push text: workers see the job title only; customers also see the worker's name and quote amount. Wording lives in `supabase/functions/send-push/templates.ts`. The repo is public: never commit real screenshots, CNICs or resident data; screenshot-reader tests use synthetic fixtures only (`services/screenshot-reader/fixtures/synthetic`). No real CNIC/resident data anywhere until backup/restore is tested (free tier has no PITR).
- Every day boundary (dashboard periods, dues, reports) is Karachi time (`Asia/Karachi`), not UTC.
- Dues screenshots must never leave our system (Shariq): the reader service is OFF; use no third-party OCR. No third-party crash reporting either: `log_client_error(...)` writes `public.client_errors` (no app-role access); staff read via `admin_client_errors(...)`.
- Worker auth: phone + WhatsApp OTP. `auth.users.phone` is `92300...` (no `+`); `profiles.phone` keeps `+92...`. Workers can change name/phone in Settings (0066: code to the new number, change logged for staff to mark reviewed); customer/staff numbers stay locked. DEV only sends codes to numbers on the dashboard Test Phone Numbers list; others fail `sms_send_failed`. Static test OTPs must never be committed or set on hosted.
- Edge Functions: `send-push` is `verify_jwt = false` by design (database caller, `x-push-secret` from Vault); do not "harden" it. `admin-2fa` is `verify_jwt = true`. `admin-password-reset` and `admin-signin-ticket` are `verify_jwt = false` and check Turnstile themselves. `storage-cleanup` takes a shared secret from Vault; its switch `storage_orphan_cleanup_enabled` is OFF and only the owner turns it on. Secrets are server-only; only `.env.example` is committed.
- Admin portal: never use the service-role key. The layout, every page/view, every route handler and every action run `requireAdmin()`; `src/proxy.ts` only refreshes cookies and redirects. Pages/views must gate themselves: Next.js does not re-run a layout on client-side navigation. An admin session lasts **2 days** after the emailed code, enforced in the DB, and there is **no idle logout** (`IDLE_LIMIT_SECONDS` is a test/drill override only). `scripts/admin-session-rule.test.mjs` guards this; do not change the length or add an expiry/idle timeout without the owner. `scripts/admin-routes.test.mjs` guards per-page gating.
- Admin person data: `profiles` RLS is own-row only (0123), so new portal reads of people must go through an `admin_*` security-definer function (CNIC masked), never `from('profiles')`.
- Admin reset takeover paths stay closed (0068/0069): a trigger refuses every admin password change except the reset functions; sign-in codes need a password session. No authenticator app (owner). New admin DB functions need `is_admin()`, an audit row, explicit grants, and pgTAP as password-only admin/resident/worker/anon.
- Worker app code: an action button uses `useActionLock` (never its own busy flag); a screen that loads one thing by id uses `useKeyedLoad`, other reloads `createNewest`; "could not reach the server" is decided only by `isNetworkError`; a voice recording is saved with `saveVoice`; every Sign out goes through `lib/signOut.ts` and ends only this phone's session; a new tab screen's ScrollView sets `contentInsetAdjustmentBehavior="automatic"`.
- Portal code: a menu, tab, filter or page link contains `<LinkPending />`; a detail loader uses `missingOrThrow`; a count loader returns null on an error and the list says "Not loaded"; a hand-written form uses `useKeepTyped` (and `useKeptNotice` when it can leave the page); a stored document is shown with `DocFile`. The standalone copy lacks the dues screenshot check: apply patches there, never copy whole files from `features/dues`.
- App conventions (worker paths are in `DHA Works - Worker`): all worker text in `src/i18n/en.ts`; no `select('*')`; paged lists; short-lived signed URLs. Realtime is published only for `public.notifications`; screens refresh via `src/features/live/useLiveRefresh.ts`; do not publish job tables.

## Out of scope / never touch

- W09 direct requests, GPS tracking, chat, online payment, refunds. Nearest / "within X km" is a phase-centre estimate, not GPS.
- If a requirement is unclear, build the clear part and add it to `docs/OPEN-QUESTIONS.md`; do not invent product behavior.
- Relay project (`crhqgcphpivsjoqzgfzd`, project id `Relay`) and abandoned `dha-suite` (`qfxpluotmrxmxqseelnh`). Stop Relay only with `supabase stop --project-id Relay`; never modify either. The Supabase MCP connector is on an old account; use the Supabase CLI.
- Where changes go (owner, 22 Dec 2026, worker app changed 29 Dec): worker app = its own repository `DHAWorks-Worker`, `main` (`C:\Users\Abdullah Ali\DHA Works - Worker`; `apps/worker` here is an old copy, do not change it); database files = `dev` here; customer app = always a branch and a pull request; admin portal = straight to the standalone `main` once tested (`C:\Users\Abdullah Ali\DHA Works - Admin Portal`; a push deploys on Vercel), with `apps/admin` on `dev` kept in step. This repository's `main` must not be pushed. A portal change that needs a new migration waits until that migration is on DEV.
- Never run `npm audit fix`, also not without `--force`: it moves the Expo packages.

## Workflow

- Finished, tested work is committed and pushed to `dev` (owner's standing instruction). DEV database pushes, function deploys, secrets, switches and data on DEV need the owner's yes each time. Stage explicit paths; other AI sessions share this tree, so never sweep in or revert files you did not change. End commit messages with the `Co-Authored-By` line for the model.
- Enable the pre-push hook once per clone: `git config core.hooksPath .githooks` (blocks `main`, checks pushed commits).
- Run checks for what you touched; after migration changes run the hosted pgTAP suite, after throwaway scripts reset TEST.
- CI (`.github/workflows/ci.yml`) runs the safety guards, worker/admin typecheck + lint + test, pgTAP, Deno tests of all five Edge Functions, pytest and gitleaks. It does not run `admin:build`, `deno lint`/`fmt` or `safety:prod-ready`.
- Release tags: `admin-vX.Y.Z` / `worker-vX.Y.Z` (`docs/RELEASES.md`).
