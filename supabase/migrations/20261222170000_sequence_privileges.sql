-- 0138: number counters (sequences) get no app-role rights by default, like tables and functions since 0015.
-- 0015 did not cover them. Hosted DEV and TEST already have none, but a freshly built database (seen in CI on 22 Dec 2026) gives
-- anon, authenticated and service_role all rights on every sequence, so a new production project could too: a stranger's role could
-- then move the job and person code counters. On DEV and TEST this changes nothing.
revoke all on all sequences in schema public from public, anon, authenticated, service_role;

-- The one that is needed: staff add service categories as `authenticated` (row level security decides who may, 0006).
grant usage, select on sequence public.categories_id_seq to authenticated;

-- Sequences of later migrations.
alter default privileges for role postgres in schema public revoke all on sequences from public, anon, authenticated, service_role;
