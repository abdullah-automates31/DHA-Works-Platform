# AGENTS.md

DHA Works is a home-services marketplace for DHA Karachi. Backend first: Supabase/Postgres (RLS + RPCs). Two apps live here: `apps/worker` (Expo SDK 58; screens W01-W08 and W10-W18 plus Settings, My Dues, reviews, error screen) and `apps/admin` (Next.js 16; screens A01-A15 plus Dues, Worker requests, Reviews, dashboard v3). The customer app is NOT in this repository: it is Shariq Bhai's Kotlin repo `ShariqKhan96/DHAWorks-Customer` (we only open branches and pull requests there, never push to its `main`); do not scaffold one here. UI reference: `C:\Users\Abdullah Ali\DHA-Works-UI\` (`SPEC.md` + screenshots; ignore `.dc.html`).

`docs/` is the source of truth. Read `docs/PROJECT-OVERVIEW.md` (one page, 4 Dec 2026), then `docs/HANDOVER.md` section 0, `docs/WORKER-APP.md` and `docs/ADMIN-PORTAL.md`; `docs/DECISIONS.md` wins conflicts and `docs/DB-API-DESIGN.md` is the DB/API spec. README and HANDOVER status sections are partly stale: `supabase migration list --linked` and actual test output win.

## State and layout

- Minimal npm workspace at the root (`npm install`); npm only, no pnpm/Turborepo; CI runs in `.github/workflows/ci.yml` (apps, pgTAP, Edge tests, gitleaks). `apps/worker`, `apps/admin`, `packages/supabase`. `packages/shared` and `ui-native` are planned, not created.
- `packages/supabase/database.types.ts` is generated (`supabase gen types typescript --local`/`--linked`); regenerate after schema changes, never hand-edit.
- 107 migration files in `supabase/migrations` (0102 and 0103 are the newest on DEV; 0104 and 0105 exist and pass on the hosted TEST project but are NOT applied on DEV; next free migration 0106, 0100 reserved) (timestamp names `2026...`, numbered 0001-0017 and 0020-0099 and 0101); all applied on linked DEV (`xiozwoocisesgmegewww`) and on the hosted TEST project (`bqjzzjhwcxvomcabpyfm`). Next free number: 0098 (take it from the latest file on `dev`). 0018/0019 are unapplied proposals in `supabase/proposals/`; do not move them.
- `supabase/dev/` is LOCAL-ONLY, except `hosted_dev_fake_open_jobs.sql` (DEV dashboard SQL Editor only; adds `[FAKE]` jobs, never users/auth). Never run the other seed/approve scripts on a hosted project. There is no `seed.sql`; pgTAP expects an empty database.
- Edge Functions: `send-push` (FCM push for both apps, deployed on DEV 7 Nov; see its README) is called by the database (notifications insert trigger + 10-minute retry cron, migration 20261107100229) and gated by `x-push-secret` checked against Vault, with `verify_jwt = false` on purpose, so do not "harden" it. `admin-2fa` is deployed on DEV with `verify_jwt = true`; it sends via Brevo (`ADMIN_MAIL_API_KEY`, `ADMIN_MAIL_FROM`; the key is a v3 API key, not SMTP). Local `ADMIN_MAIL_MODE=dev-log` prints the code and is refused for hosted addresses.
- Realtime is published only for `public.notifications` (0020). Worker screens refresh on a notification (`apps/worker/src/features/live/useLiveRefresh.ts`); do not publish job tables.
- Local stack (project id `dha-works`, ports 5532x) is RETIRED: **no Docker** (owner, 20 Nov 2026). Never start Docker Desktop or the local stack; do not propose them.

## Commands (Windows; NO Docker since 20 Nov 2026)

Tests without Docker: a separate hosted TEST project (`bqjzzjhwcxvomcabpyfm`, fake data only) linked in the folder `C:/Users/Abdullah Ali/dha-works-testdb` (never link this repo to it). `node scripts/test-db-hosted.cjs [--reset] [--push] [--only name]` runs all pgTAP files (62 files, all green on 4 Dec 2026); `--reset --no-tests` wipes and re-migrates it. Attack drills accept `--hosted`: `challenge-admin-reset-local.cjs` (71 checks), `challenge-admin-session-local.cjs` (46), `challenge-busy-worker-local.cjs` (71); run a reset before each. The worker app uses `apps/worker/.env`, which points at hosted DEV. The `db:local` commands below are history only.

```powershell
npm run db:local -- start | stop | status
npm run db:local -- db reset          # applies all migrations
npm run db:local -- test db           # 36 pgTAP files, 1406 assertions
npm run db:local -- test db supabase/tests/claim_job.test.sql   # one file
npm run db:local -- db lint --local
npm run safety:supabase               # config guard
npm run safety:test                   # 31 tests
npm run safety:prod-ready             # 4 blockers; ADMIN_2FA_EMAIL etc.
```

- Use `npm run db:local --` for local Supabase commands. It copies `supabase/` to git-ignored `.supabase-local/` and adds the five static test OTPs; plain `supabase start` has no test OTPs. The wrapper blocks `--linked`, `--project-ref`, `--db-url`, `--workdir`; use the plain CLI for hosted read-only checks.
- Worker (`apps/worker`): `npm run worker:typecheck`, `worker:lint`, `worker:test` (419 node:test tests); bundle check `npx expo export --platform ios` (or android) from `apps/worker`.
- Admin (`apps/admin`): `npm run admin:typecheck`, `admin:lint`, `admin:test` (159; the standalone portal copy has 142), `admin:build`; attack drills `node scripts/challenge-admin-session-local.cjs --hosted` (46 checks) and `challenge-admin-reset-local.cjs --hosted` (71); QA record `docs/ADMIN-QA.md`; releases are tags (`docs/RELEASES.md`).
- Functions: in `send-push`, `deno test` (13), `deno lint` and `deno fmt --check`; in `admin-2fa`, `deno test` (15) and `deno lint`.
- Single app test: `node --test apps/worker/src/features/quote/rules.test.ts` (same pattern for admin).
- `.sh` scripts need Git Bash: `& "C:\Program Files\Git\bin\bash.exe" <script>`. Concurrency: `supabase/tests/concurrency/{accept,claim,register}_race.sh` against local only, then `db reset`. Proposal tests: `supabase/proposals/run_proposal_test.sh`.
- Worker local run: `apps/worker/.env` (gitignored) points at the PC's LAN IP and local anon key; the user runs `npx expo start --lan` in their own PowerShell and tests in Expo Go on iPhone (Android untested on device). Local test numbers use fixed OTPs and send nothing.
- Admin local run: start the stack, seed with `supabase/dev/seed_local_admin.sql` and `seed_local_operations.sql`, serve `admin-2fa` with `ADMIN_MAIL_MODE=dev-log`, set `apps/admin/.env.local`, then `npm run admin` (localhost:3000). Details in `docs/ADMIN-PORTAL.md`.
- Hosted: the linked project is DEV. Run `db push` only when the user explicitly asks in the current task, after checking branch `dev`, ref `xiozwoocisesgmegewww`, and that `db push --dry-run` lists only expected migrations. Never push `main`; no production project exists. Never deploy functions or set secrets unless asked.
- Hosted config only via `npm run supabase:config-push -- <dev|production>` (check-only without `--run`; CLI 2.109.1 pinned). Never run raw `supabase config push`. On DEV, auth providers and rate limits are managed in the Dashboard, not by config push (the shared config has Twilio off).
- Tooling: use the Write tool for scratch files; PowerShell quoting and heredocs are fragile here.

## Hard rules

- Business rules live in the database: state-machine RPCs, RLS, server-computed quote totals. Apps call RPCs; never reimplement transitions or totals client-side.
- Schema changes are new files only; never edit an applied migration or hand-edit a local/hosted DB. Apply locally with `db reset`; push to DEV only as above.
- Claim-and-lock with customer approval is current (0031 + 0043): a worker claims an open job with a price via `accept_job`, which sends the quote and makes the job `quoted`, locked to that worker (a second worker is refused; the job leaves the feed). The customer then calls `accept_quote` (job `scheduled` at the customer's time, cash amount set), `reject_quote` (shown as "Replace worker": job reopens, worker excluded) or `cancel_job`. After acceptance `replace_worker` reopens the job and excludes the old worker (no re-quote; revisions are MVP 2). `express_interest`/`submit_quote` are unused by the worker app; the competition model is superseded.
- Cash is worker-only (Shariq, 9 Nov; `20261109130000_worker_only_cash`): `record_cash_worker` is write-once and closes the job as `cash_collected` at once; `confirm_cash_resident` refuses; a rating below 3 files a `poor_work` report. A material bill is required at `complete_job` when the accepted quote has materials > 0, and the worker can attach it any time before (`attach_material_bill`, 0045; the customer sees it in view quote); a filed bill cannot be deleted by the worker. The worker proposes the visit window and accepting the quote books it (0044); rejected/cancelled jobs are hidden from workers.
- Privacy: before acceptance never expose resident name, phone, plot or address (not in notifications). Push text: workers see the job title only; customers also see the worker's name and the quote amount (Shariq, 7 Nov). Wording is in `supabase/functions/send-push/templates.ts`. Helpline/FAQ stay hidden until `app_settings.helpline_enabled`. Do not put real CNIC/resident data anywhere until a backup/restore is tested (free tier has no PITR).
- Worker auth: phone + WhatsApp OTP; email login removed (`profiles.email` stays nullable). `auth.users.phone` has no `+` (`92300...`), `profiles.phone` keeps `+92...`. The sign-in phone is locked (0034); there is no Change number feature. Fixed test OTPs live only in generated `.supabase-local/`, never `supabase/config.toml` or a hosted project. Production WhatsApp is not configured.
- Secrets: `SUPABASE_SERVICE_ROLE_KEY`, `FIREBASE_SERVICE_ACCOUNT` (Edge Function secret), the Vault entry `push_webhook_secret`, `ADMIN_MAIL_API_KEY`, `SUPABASE_AUTH_SMS_TWILIO_AUTH_TOKEN` are server-only; only `.env.example` is committed.
- Grants: least privilege. Since 0015 new tables/views get no app-role privileges by default; each migration grants exactly what is needed, never TRUNCATE/REFERENCES/TRIGGER/MAINTAIN. `service_role` bypasses RLS; 0014 column grants are pinned by `service_role_grants.test.sql`. Never give app roles `device_tokens` or write access to `notifications`.
- The 0010 read views are security-definer and filter on `auth.uid()`; the Supabase advisor warning is expected.
- Admin portal: never use the service-role key. Every signed-in portal screen/server action goes through `requireAdmin()`; `src/proxy.ts` only refreshes cookies and redirects. `is_admin()` also requires a session verified by `admin-2fa`; since 0060 (18 Nov) the emailed code is asked only at sign-in and a verified session lasts until sign-out (HARD RULE, owner 5 Dec 2026: never add an expiry, a maximum age or an idle logout; guarded by `scripts/admin-session-rule.test.mjs`; the 12-hour limit of 0095 was removed by 0097). 0096 refuses storage file names with a `..` folder, a leading slash or a double slash. Admin accounts are invited by a verified admin; the first admin is seeded by SQL. Forgot password (0068, 0069, 20 Nov): the `admin-password-reset` Edge Function (verify_jwt = false, checks Turnstile itself) emails a code; a trigger on `auth.users` refuses every other admin password change (so Supabase recover and magic links cannot take over an admin); emailed sign-in codes need a password session; the first password sign-in after a reset skips the code once (10-minute marker). Do not weaken any of this. No authenticator app (owner). New admin DB functions need `is_admin()`, an audit row, explicit grants and pgTAP for password-only admin/resident/worker/anon. The emailed code is the interim second factor; TOTP needs a paid plan and is a `safety:prod-ready` blocker. Read `apps/admin/AGENTS.md` before Next.js work: this Next 16 differs from training data (docs in `node_modules/next/dist/docs/`; `next dev` re-adds that file, keep it).
- App conventions: all worker text is in `apps/worker/src/i18n/en.ts`; no `select('*')`; paged lists, short-lived signed URLs and stable image sources; guards live in `apps/worker/src/lib/{queryRules,textRules}.test.ts` and admin rule tests.
- Out of scope: W09 direct requests, GPS tracking, chat, online payment, refunds; the customer app is Shariq's repository (pull requests only). The Nearest sort and "within X km" use a phase-centre estimate, not GPS. For unclear requirements, build the clear part and add to `docs/OPEN-QUESTIONS.md`; do not invent product behavior.

## Never touch

- Relay project (`crhqgcphpivsjoqzgfzd`; local project id `Relay`), an old product: stop it with `supabase stop --project-id Relay`, never modify it.
- Abandoned `dha-suite` (`qfxpluotmrxmxqseelnh`). The Supabase MCP connector is logged into the old account (sees Relay); use the Supabase CLI for this project.
- `main` must not be pushed to; work on `dev`.

## Workflow

- CI exists (`.github/workflows/ci.yml`) but there is no repo-wide test/lint script. Run the checks for what you touched; after migration changes run `test db`, after throwaway scripts run `db reset`.
- Enable the pre-push hook once per clone: `git config core.hooksPath .githooks`. It checks the Supabase config in pushed commits and blocks `main`.
- Ask before committing or pushing. End commit messages with the `Co-Authored-By` line for the model doing the work.
