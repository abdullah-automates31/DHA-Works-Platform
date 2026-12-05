-- 0096: no storage file name may walk out of its folder (security audit, 5 Dec 2026).
--
-- Every upload policy checks that the FIRST folder of the file name is the caller's id, and many database functions
-- store a path only if it starts with "<caller id>/". A name such as "<my id>/../<someone else's id>/photo.jpg" passes
-- both checks while pointing at another user's folder if any layer ever treated ".." as "go up". Nothing does today
-- (object names are plain text), but one rule closes the door for every bucket, present and future.
--
-- A RESTRICTIVE policy is combined with AND with all the existing permissive upload rules, so it needs no change to
-- them. It refuses a name that has a ".." folder, a leading slash, or an empty folder (double slash). Only the app
-- roles are affected; the service role and the Edge Functions are not (they bypass row-level security).
-- The apps name files "<user id>/<timestamp or id>.<ext>", which this never touches.

create policy storage_name_guard_insert on storage.objects
  as restrictive for insert to authenticated
  with check (name !~ '(^|/)\.\.(/|$)' and name !~ '^/' and name !~ '//');

create policy storage_name_guard_update on storage.objects
  as restrictive for update to authenticated
  using (true)
  with check (name !~ '(^|/)\.\.(/|$)' and name !~ '^/' and name !~ '//');
