# DHA Works

A home-services marketplace for DHA Karachi. A verified resident posts a repair job with photos, several **verified** workers send **itemised quotes**, the resident accepts one, the work is done, and the customer pays **cash**. DHA staff verify every worker and resident and handle reports.

> Status (5 Dec 2026): **the database (migrations 0001 to 0097), the Worker app and the admin portal are built, tested and running on the hosted DEV project; the admin portal is live on Vercel; the customer app is Shariq Bhai's separate Kotlin repository, to which we send pull requests.** Not production-ready (3 Dec audit): see [docs/MVP-READINESS.md](docs/MVP-READINESS.md). Start with [docs/PROJECT-OVERVIEW.md](docs/PROJECT-OVERVIEW.md) (one page for everything) and [docs/HANDOVER.md](docs/HANDOVER.md) section 0 (newest facts and next steps); release tags are in [docs/RELEASES.md](docs/RELEASES.md).

## The three products

| Product | Who uses it | Tech |
| --- | --- | --- |
| **DHA Works** (customer app) | DHA residents | Kotlin Multiplatform, Android first; **Shariq Bhai's own repository** (`ShariqKhan96/DHAWorks-Customer`), not in this repository |
| **DHA Works - Worker** (worker app) | Plumbers, electricians, AC technicians and similar | Expo (React Native) + TypeScript, Android first |
| **DHA admin portal** | DHA staff | Next.js 16 + TypeScript on Vercel (this repository, plus a standalone copy that Vercel builds) |

Backend for all three: **Supabase** (Postgres with Row Level Security, Auth, Storage, Realtime, Edge Functions).

## Documentation map

Read in this order if you are new. **Start with [docs/PROJECT-OVERVIEW.md](docs/PROJECT-OVERVIEW.md)**, a one-page picture of what exists today in all three products and the backend.

| # | Document | What it answers |
| --- | --- | --- |
| 1 | [docs/IDEA.md](docs/IDEA.md) | The full idea in depth: problem, vision, who it is for, how it works |
| 2 | [docs/FEATURES.md](docs/FEATURES.md) | Every feature by app, in scope now vs later |
| 3 | [docs/USER-FLOWS.md](docs/USER-FLOWS.md) | Step-by-step journeys for customers, workers and staff |
| 4 | [docs/PRD.md](docs/PRD.md) | Product requirements: roles, job lifecycle, quotes, cash, verification, reports, reviews |
| 5 | [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | System design, repo layout, state machine, backend logic, environments |
| 6 | [docs/DATA-MODEL.md](docs/DATA-MODEL.md) | Summary of tables and database rules |
| 6a | [docs/DB-API-DESIGN.md](docs/DB-API-DESIGN.md) | **Source of truth for the database and mobile APIs:** state machine, tables, RPCs per screen, RLS, open questions |
| 6b | [docs/HANDOVER.md](docs/HANDOVER.md) | **Read first in a new session:** current state, what is built, what is pending, exact next steps |
| 6c | [docs/DEMO-SCRIPT.md](docs/DEMO-SCRIPT.md) | **History (the 27 Nov demo is not DHA Works):** devices, clean demo data, the 9-step story, checklists, things not to show, E2E bug log |
| 6d | [docs/HANDOFF-SCREENSHOT-CHECK.md](docs/HANDOFF-SCREENSHOT-CHECK.md) | **Dues screenshot check (reader OFF by Shariq 26 Nov):** what is built, rules, DEV state, next steps, a prompt for another AI tool |
| 7 | [docs/SECURITY.md](docs/SECURITY.md) | What we protect, auth, RLS, storage, abuse controls, incident response |
| 8 | [docs/UI-UX.md](docs/UI-UX.md) | Design direction, palette, screens, component rules, worker and admin plans |
| 9 | [docs/TESTING.md](docs/TESTING.md) | Test strategy and the tests that matter most |
| 10 | [docs/ROADMAP.md](docs/ROADMAP.md) | Milestones M0 to M11, MVP phases, what waits for later |
| 11 | [docs/DECISIONS.md](docs/DECISIONS.md) | Decisions already made, with dates |
| 12 | [docs/OPEN-QUESTIONS.md](docs/OPEN-QUESTIONS.md) | Everything still pending, including questions for Shariq Bhai |
| 13 | [docs/SETUP.md](docs/SETUP.md) | Planned developer setup (Windows, no Mac) |
| 14 | [docs/GLOSSARY.md](docs/GLOSSARY.md) | Terms used across the docs |
| 15 | [docs/WORKER-APP.md](docs/WORKER-APP.md) | Worker app: screen-to-backend map and how to run it |
| 16 | [docs/ADMIN-PORTAL.md](docs/ADMIN-PORTAL.md) | Admin portal: screens, security, how to run and test it, and a section per release (dashboard v3 on 4 Dec is the newest) |
| 17 | [docs/ADMIN-QA.md](docs/ADMIN-QA.md) | Admin portal QA record: what was clicked, bugs found and fixed, audit, what is still open |
| 18 | [docs/TEST-PLAN.md](docs/TEST-PLAN.md) | The end-to-end rehearsal with real phones, edge cases and security checks |
| 20 | [docs/MVP-READINESS.md](docs/MVP-READINESS.md) | The 3 Dec production-readiness audit and what is left (production and Apple items set aside) |
| 21 | [docs/E2E-TEST-CHECKLIST.md](docs/E2E-TEST-CHECKLIST.md) | The full end-to-end script for both phones and the admin portal (written 3 Dec, not yet run) |
| 22 | [docs/ENVIRONMENTS.md](docs/ENVIRONMENTS.md) | DEV, TEST and production, app variants, the customer app on the emulator, builds and installs |
| 19 | [docs/RELEASES.md](docs/RELEASES.md) | **Release tags** (`admin-vX.Y.Z`, `worker-vX.Y.Z`): how to find and fetch the exact code of each release |

## Source of truth

These files were assembled from the Google Docs written during planning and then updated on 26 to 27 October 2026 to the competing-quotes model confirmed with Shariq Bhai and the three UI designs. Where a document says **Pending**, the decision has not been confirmed with Shariq Bhai. Where two sources disagree, [docs/DECISIONS.md](docs/DECISIONS.md) records which one wins.

## Repository layout

```
DHA-WORKS/
  apps/
    worker/        Expo SDK 58 app (worker)
    admin/         Next.js 16 admin portal
  packages/
    supabase/      generated database types (never hand-edit)
  supabase/
    migrations/    SQL (schema, RLS, functions): 100 files, 0001 to 0097
    functions/     Edge Functions: admin-2fa, admin-password-reset, send-push
    tests/         pgTAP tests: 63 files
    dev/           fake-data scripts for hosted DEV (read the header of each first)
  services/
    screenshot-reader/   dues screenshot reader (built, OFF by decision)
  scripts/         test runners, attack drills, audits
  docs/            everything listed above
```

There is no `apps/customer`: the customer app is Shariq Bhai's repository. `packages/shared` and `ui-native` were planned and not created.

## People

- **Builder:** Abdullah
- **Mentor / product owner:** Shariq Bhai
