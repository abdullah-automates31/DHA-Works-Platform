# AGENTS.md

DHA Works is a home-services marketplace for DHA Karachi. Backend first: Supabase/Postgres with RLS and RPCs.

## Layout

- `apps/worker`: Expo SDK 58 / Expo Router / RN 0.88 / TypeScript, Android first.
- `apps/admin`: Next.js 16.4.5 portal, deployed on Vercel.
- `supabase/`: migrations, Edge Functions (`send-push`, `admin-2fa`, `admin-password-reset`), pgTAP tests, DEV seed scripts.
- `packages/supabase/database.types.ts`: generated from the DB; never hand-edit.
- `services/screenshot-reader`: Python dues-screenshot OCR; built but OFF by decision.
- `scripts/`: hosted pgTAP runner, attack drills, safety guards.
- `docs/`: product and DB docs; source of truth.
- The customer app is **not here**: Shariq Khan's Kotlin repo `ShariqKhan96/DHAWorks-Customer`. Open branches/PRs only, never push its `main`, and do not scaffold one here. UI reference: `C:\Users\Abdullah Ali\DHA-Works-UI\` (`SPEC.md`, screenshots; ignore `.dc.html`).

## Read first

- `docs/PROJECT-OVERVIEW.md`, then `docs/HANDOVER.md` section 0, `docs/WORKER-APP.md`, `docs/ADMIN-PORTAL.md`.
- `docs/DECISIONS.md` wins conflicts; `docs/DB-API-DESIGN.md` is the DB/API spec.
- Status prose and counts drift (README, `docs/TESTING.md`, older HANDOVER blocks; `CLAUDE.md` is a dated session log). Trust migrations, scripts and actual test output.
- Before Next.js work read `apps/admin/AGENTS.md`: Next 16.4.5 differs from training data; guides are in `node_modules/next/dist/docs/`. `next dev` re-adds that file; keep it.

## Commands

Root is npm workspaces (npm only, no pnpm/Turborepo). There is no repo-wide test task; run the checks for what you touched.

| Area | Commands |
| --- | --- |
| Worker | `npm run worker:typecheck` -> `npm run worker:lint` -> `npm run worker:test` |
| Admin | `npm run admin:typecheck` -> `npm run admin:lint` -> `npm run admin:test` -> `npm run admin:build` |
| One test file | `node --test apps/worker/src/features/quote/rules.test.ts` (same pattern for admin) |

- App unit tests are `node --test` with `*.test.ts`, not Jest/Vitest. `npm install` at the root once.
- Admin dev: `npm run admin` (port 3000); `apps/admin/.env.local` points at hosted DEV.
- Worker dev: `apps/worker/.env` points at hosted DEV; the user starts `npx expo start --lan` themselves. Don't start Metro unprompted.
- Worker phone builds: the dev APK is standalone (no dev client/Metro); build with `npx eas-cli build --profile development --platform android --non-interactive --no-wait` from `apps/worker`, then `adb install -r`. Do not retry local Android release builds: the space in the Windows user folder breaks the NDK/CMake paths.
- Other checks: `npx expo export --platform ios` (or `android`) from `apps/worker`; `deno test` + `deno lint` in each function (`send-push` also `deno fmt --check`); `pip install -r requirements-dev.txt` then `python -m pytest -q` in `services/screenshot-reader`.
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
- Check applied state with `supabase migration list --linked` (read-only). Push to DEV only when the user asks in the current task: branch `dev`, ref `xiozwoocisesgmegewww`, and `supabase db push --dry-run` listing only expected migrations. Never push `main`; no production project exists. Never deploy functions or set secrets unless asked.
- After schema changes regenerate types from Git Bash: `supabase gen types typescript --linked > packages/supabase/database.types.ts`. PowerShell 5.1 `>` writes UTF-16 and corrupts the file.
- Grants are least privilege: since 0015 new tables/views get no app-role privileges; grant exactly what each migration needs. `quotes` has column-level grants, so every new column needs an explicit grant. Never grant TRUNCATE/REFERENCES/TRIGGER/MAINTAIN; never give app roles `device_tokens` or write access to `notifications`.
- The 0010 read views are security-definer and filter on `auth.uid()`; the Supabase advisor warning is expected.
- `supabase/dev/` holds fake seeds. `hosted_dev_*.sql` are DEV SQL Editor only (add jobs, never users/auth). Do not run other seeds on hosted projects except the attack drills that seed TEST.
- Config changes only via `npm run supabase:config-push -- <dev|production>` (check-only; add `--run` to push). Never raw `supabase config push`. On DEV, auth providers and rate limits are dashboard-managed. CLI is pinned to 2.109.1.

## Product and security rules

- Claim-and-lock is current: worker `accept_job` -> `quoted` (locked, leaves the feed); customer `accept_quote` -> `scheduled` (customer time, cash amount set), `reject_quote` ("Replace worker"; reopens, worker excluded) or `cancel_job`. `replace_worker` after acceptance reopens and excludes the old worker; no re-quote. `express_interest`/`submit_quote` are unused.
- Cash is worker-only: `record_cash_worker` is write-once and closes as `cash_collected`; `confirm_cash_resident` refuses. A rating below 3 files a `poor_work` report. If the accepted quote has materials > 0, `complete_job` requires a material bill; a filed bill cannot be deleted.
- Privacy: before acceptance never expose resident name, phone, plot or address. Push text: workers see the job title only; customers also see the worker's name and quote amount. Wording lives in `supabase/functions/send-push/templates.ts`. The repo is public: never commit real screenshots, CNICs or resident data; screenshot-reader tests use synthetic fixtures only (`fixtures/synthetic`). No real CNIC/resident data anywhere until backup/restore is tested (free tier has no PITR).
- Every day boundary (dashboard periods, dues, reports) is Karachi time (`Asia/Karachi`), not UTC.
- Dues screenshots must never leave our system (Shariq): the reader service is OFF; use no third-party OCR.
- Worker auth: phone + WhatsApp OTP. `auth.users.phone` is `92300...` (no `+`); `profiles.phone` keeps `+92...`. Workers can change name/phone in Settings (0066: code to the new number, change logged for staff to mark reviewed); customer/staff numbers stay locked. DEV only sends codes to numbers on the dashboard Test Phone Numbers list; others fail `sms_send_failed`. Static test OTPs must never be committed or set on hosted.
- Edge Functions: `send-push` is `verify_jwt = false` by design (database caller, `x-push-secret` from Vault); do not "harden" it. `admin-2fa` is `verify_jwt = true`. `admin-password-reset` is `verify_jwt = false` and checks Turnstile itself. Secrets are server-only; only `.env.example` is committed.
- Admin portal: never use the service-role key. The layout, every page/view, every route handler and every action run `requireAdmin()`; `src/proxy.ts` only refreshes cookies and redirects. Pages/views must gate themselves: Next.js does not re-run a layout on client-side navigation. An admin session lasts **2 days** after the emailed code, enforced in the DB, and there is **no idle logout** (`IDLE_LIMIT_SECONDS` is a test/drill override only). `scripts/admin-session-rule.test.mjs` guards this; do not change the length or add an expiry/idle timeout without the owner. `scripts/admin-routes.test.mjs` guards per-page gating.
- Admin reset takeover paths stay closed (0068/0069): a trigger refuses every admin password change except the reset functions; sign-in codes need a password session. No authenticator app (owner). New admin DB functions need `is_admin()`, an audit row, explicit grants, and pgTAP as password-only admin/resident/worker/anon.
- App conventions: all worker text in `apps/worker/src/i18n/en.ts`; no `select('*')`; paged lists; short-lived signed URLs. Realtime is published only for `public.notifications`; screens refresh via `apps/worker/src/features/live/useLiveRefresh.ts`; do not publish job tables.

## Out of scope / never touch

- W09 direct requests, GPS tracking, chat, online payment, refunds. Nearest / "within X km" is a phase-centre estimate, not GPS.
- If a requirement is unclear, build the clear part and add it to `docs/OPEN-QUESTIONS.md`; do not invent product behavior.
- Relay project (`crhqgcphpivsjoqzgfzd`, project id `Relay`) and abandoned `dha-suite` (`qfxpluotmrxmxqseelnh`). Stop Relay only with `supabase stop --project-id Relay`; never modify either. The Supabase MCP connector is on an old account; use the Supabase CLI.
- `main` must not be pushed; work on `dev`. The standalone admin portal (`C:\Users\Abdullah Ali\DHA-Works-Admin-Portal`, `main` -> Vercel) is a separate copy kept in step by copying files; a push there deploys, so ask first.

## Workflow

- Ask before committing or pushing. Stage explicit paths; other AI sessions share this tree, so never sweep in or revert files you did not change. End commit messages with the `Co-Authored-By` line for the model.
- Enable the pre-push hook once per clone: `git config core.hooksPath .githooks` (blocks `main`, checks pushed commits).
- Run checks for what you touched; after migration changes run the hosted pgTAP suite, after throwaway scripts reset TEST.
- CI (`.github/workflows/ci.yml`) runs the safety guards, worker/admin typecheck + lint + test, pgTAP, Deno tests (`admin-2fa`, `send-push` only), pytest and gitleaks. It does not run `admin:build`, `deno lint`/`fmt`, `admin-password-reset` tests or `safety:prod-ready`.
- Release tags: `admin-vX.Y.Z` / `worker-vX.Y.Z` (`docs/RELEASES.md`).
