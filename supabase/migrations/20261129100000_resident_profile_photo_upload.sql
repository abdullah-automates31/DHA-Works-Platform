-- Migration 0084 (29 Nov): a resident can save a profile photo again.
--
-- Bug (found 29 Nov on a Motorola): in the customer app, "Change photo" -> take a photo -> tick did nothing. The photo is uploaded to the
-- private bucket worker-media under the resident's own folder, but since migration 0032 (6 Nov) only a WORKER may upload there
-- (can_upload_media('worker-media') allows the role worker only), so the database refused every resident upload, the app showed
-- nothing, and avatar_path stayed empty. (The test "a resident cannot upload to worker-media" kept passing, which is why nobody saw it.)
--
-- Fix, as narrow as possible, in the style of the dues screenshots (0073): a SEPARATE rule, workers keep exactly what they had.
-- A resident (registered, active) may add ONE kind of file to worker-media: an image called avatar-<digits>.jpg, .jpeg, .png or .webp
-- directly in their OWN folder (what the customer app writes: <user id>/avatar-<milliseconds>.jpg), and at most 20 files there (the app
-- deletes the photo it replaces, so one or two is normal). Anything else a resident tries to put there is still refused. The existing
-- owner rules already let them read, replace and delete their own files; staff read everything; nobody else reads them (0032 B). The
-- admin portal reads resident pictures through the same /avatar route, which uses this bucket, so they show there too.

create function public.can_upload_resident_avatar(p_name text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.profiles p
                  where p.id = (select auth.uid()) and p.role = 'resident' and p.account_status = 'active')
     and array_length(storage.foldername(p_name), 1) = 1
     and storage.filename(p_name) ~ '^avatar-[0-9]+\.(jpg|jpeg|png|webp)$'
     and (select count(*) from storage.objects o
           where o.bucket_id = 'worker-media' and o.name like (select auth.uid())::text || '/%') < 20;
$$;
revoke execute on function public.can_upload_resident_avatar(text) from public, anon;
grant execute on function public.can_upload_resident_avatar(text) to authenticated;

-- Policies on storage.objects are OR-combined: this adds a way in for residents, it does not touch the worker rule.
create policy worker_media_resident_avatar_upload on storage.objects for insert to authenticated
  with check (
    bucket_id = 'worker-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and public.can_upload_resident_avatar(name)
  );
