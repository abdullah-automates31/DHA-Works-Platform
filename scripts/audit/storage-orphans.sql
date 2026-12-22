-- DRY RUN: which stored files does nothing in the database point at? Read-only, deletes nothing (migration 0137).
--   from the folder linked to the project:  npx supabase db query --linked -f scripts/audit/storage-orphans.sql
-- The answer has counts, sizes and up to 10 sample names per bucket and kind. A name starts with the owner's user id: do not publish it.
-- Read docs/SECURITY.md section 30 before anything is ever deleted.
select private.storage_orphan_report(10) as report;
