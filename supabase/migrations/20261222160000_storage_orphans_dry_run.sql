-- Migration 0137: a DRY RUN list of stored files that nothing in the database points at. It never deletes anything.
--
-- Why (owner brief, 22 Dec 2026): the apps upload a bill, a payment screenshot, a photo or a voice clip BEFORE the database call that files it.
-- When the app dies in between, the file stays in storage for ever.
--
--   private.storage_path_refs()       every file path any table holds (one place; a new path column must be added here, a pgTAP test checks)
--   private.storage_orphans(age)      the files of job-media, dues-proof and worker-media that no path points at, older than 48 hours
--                                     (a shorter age is raised to 48 hours)
--   private.storage_orphan_report(n)  counts, sizes and n samples per bucket and kind, as JSON
--
-- identity and report-media (CNIC, police certificates, report photos) are never listed: evidence, looked at by hand only.
-- A path protects a file in ANY bucket, so a doubt always keeps the file. Kinds:
--   bill           a file in a worker's own job-media folder. It may be an abandoned upload OR a bill that was replaced: treat as evidence
--   dues_proof     a payment screenshot that no payment uses
--   job_file       a photo or voice note in a customer's folder
--   profile_media  a profile photo or voice introduction (also one that was replaced)
--
-- Closed to every app role and to service_role: run by the database owner (scripts/audit/storage-orphans.sql).

create function private.storage_path_refs()
returns table (path text)
language sql stable security definer set search_path = ''
as $$
  select voice_note_path from public.jobs where voice_note_path is not null
  union select material_bill_path from public.jobs where material_bill_path is not null
  union select storage_path from public.job_photos
  union select material_bill_path from public.quotes where material_bill_path is not null
  union select proof_path from public.dues_payments where proof_path is not null
  union select avatar_path from public.profiles where avatar_path is not null
  union select voice_intro_path from public.worker_details where voice_intro_path is not null
  union select storage_path from public.verification_documents
  union select storage_path from public.worker_requests where storage_path is not null
  union select storage_path from public.report_photos;
$$;

create function private.storage_orphans(p_min_age interval default interval '48 hours')
returns table (bucket_id text, name text, bytes bigint, stored_at timestamptz, kind text)
language sql stable security definer set search_path = ''
as $$
  select o.bucket_id, o.name, coalesce((o.metadata ->> 'size')::bigint, 0), greatest(o.created_at, o.updated_at),
         case when o.bucket_id = 'dues-proof' then 'dues_proof'
              when o.bucket_id = 'worker-media' then 'profile_media'
              when exists (select 1 from public.profiles p where p.id::text = split_part(o.name, '/', 1) and p.role = 'resident') then 'job_file'
              else 'bill' end
    from storage.objects o
   where o.bucket_id in ('job-media', 'dues-proof', 'worker-media')
     and greatest(o.created_at, o.updated_at) < now() - greatest(coalesce(p_min_age, interval '48 hours'), interval '48 hours')
     and not exists (select 1 from private.storage_path_refs() r where ltrim(r.path, '/') = o.name);
$$;

create function private.storage_orphan_report(p_samples integer default 5)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with o as materialized (select * from private.storage_orphans()),
       ranked as (select o.*, row_number() over (partition by bucket_id, kind order by stored_at) as rn from o)
  select jsonb_build_object(
    'dry_run', true, 'at', now(), 'older_than_hours', 48,
    'files', (select count(*) from o), 'bytes', (select coalesce(sum(bytes), 0) from o),
    'groups', coalesce((select jsonb_agg(g.j order by g.bucket_id, g.kind) from (
      select bucket_id, kind, jsonb_build_object(
               'bucket', bucket_id, 'kind', kind, 'files', count(*), 'bytes', sum(bytes), 'oldest', min(stored_at), 'newest', max(stored_at),
               'samples', coalesce(jsonb_agg(name order by stored_at) filter (where rn <= least(greatest(coalesce(p_samples, 5), 0), 50)), '[]'::jsonb)) as j
        from ranked group by bucket_id, kind) g), '[]'::jsonb));
$$;

revoke all on function private.storage_path_refs() from public, anon, authenticated, service_role;
revoke all on function private.storage_orphans(interval) from public, anon, authenticated, service_role;
revoke all on function private.storage_orphan_report(integer) from public, anon, authenticated, service_role;
