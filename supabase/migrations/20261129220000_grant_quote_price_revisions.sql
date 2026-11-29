-- Migration 0087 (29 Nov): fix for 0085. public.quotes is read through column-level grants (0072), so the new column
-- price_revisions was not readable by the worker app: the job status screen failed with "Try again" as soon as a quote existed.
-- The worker needs it to know whether the one price change is still available. A customer reads quotes only through the
-- resident_quotes view, which does not show it.
grant select (price_revisions) on public.quotes to authenticated;
