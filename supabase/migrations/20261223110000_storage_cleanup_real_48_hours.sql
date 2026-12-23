-- Migration 0144 (23 Dec 2026): three corrections to the deletion of unused files (0140), found in a review. The switch is not touched.
--
-- 1. 0140 counted the 48 hours from the UPLOAD. A photo that was in use until today could be deleted the same night. Now every night writes down which
--    files are unused (storage_unused_files), also while the switch is off, and a file is deleted only when it was found unused for 48 hours on end.
--    A file that is used again loses its mark. When the nights stop for more than 36 hours, the count starts again.
-- 2. 0140 protected bills from before its time by their storage date, and restoring a file from a backup renews that date. Now those bills are written
--    down by path in storage_kept_files, like every replaced bill since 0140, and the date rule goes.
-- 3. Two runs at the same time could release each other's claims, and a deletion could miss its audit row. Now a second run gets no file while the
--    claims of the first are younger than 10 minutes (the function cannot run that long); older ones belong to a run that died and are settled first.

create table private.storage_unused_files (
  bucket_id  text not null,
  name       text not null,
  first_seen timestamptz not null default now(),
  last_seen  timestamptz not null default now(),
  primary key (bucket_id, name)
);
alter table private.storage_unused_files enable row level security;
revoke all on private.storage_unused_files from public, anon, authenticated, service_role;

alter table private.storage_cleanup_claims add column unused_since timestamptz;

create function private.storage_note_unused()
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtext('storage_cleanup'));
  delete from private.storage_unused_files u
   where not exists (select 1 from private.storage_orphans() o where o.bucket_id = u.bucket_id and o.name = u.name);
  insert into private.storage_unused_files as u (bucket_id, name)
  select o.bucket_id, o.name from private.storage_orphans() o
  on conflict (bucket_id, name) do update
    set first_seen = case when u.last_seen < now() - interval '36 hours' then now() else u.first_seen end, last_seen = now();
end;
$$;
revoke all on function private.storage_note_unused() from public, anon, authenticated, service_role;

-- Bills without a record: every unused file in a folder that is not a customer's.
insert into private.storage_kept_files (path, reason)
select o.name, 'unused bill stored before 0144'
  from storage.objects o
 where o.bucket_id = 'job-media'
   and not exists (select 1 from private.storage_path_refs() r where ltrim(r.path, '/') = o.name)
   and not exists (select 1 from public.profiles p where p.id::text = split_part(o.name, '/', 1) and p.role = 'resident')
on conflict (path) do nothing;

create or replace function private.storage_cleanup_candidates()
returns table (bucket_id text, name text, bytes bigint, stored_at timestamptz, kind text)
language sql stable security definer set search_path = ''
as $$
  select o.bucket_id, o.name, o.bytes, o.stored_at, o.kind
    from private.storage_orphans() o
    join private.storage_unused_files u on u.bucket_id = o.bucket_id and u.name = o.name
   where o.bucket_id in ('job-media', 'dues-proof', 'worker-media')
     and u.first_seen <= now() - interval '48 hours'
     and u.last_seen > now() - interval '36 hours'
     and not exists (select 1 from private.storage_kept_files k where k.path = o.name);
$$;
drop table private.storage_cleanup_state;

create or replace function public.storage_cleanup_settle()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_deleted integer;
  v_left integer;
begin
  perform pg_advisory_xact_lock(hashtext('storage_cleanup'));
  with gone as (
    delete from private.storage_cleanup_claims c
     where not exists (select 1 from storage.objects o where o.bucket_id = c.bucket_id and o.name = c.name)
    returning c.*
  )
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, reason)
  select null, 'storage_orphan_deleted', 'storage.objects', g.bucket_id || '/' || g.name,
         jsonb_build_object('bucket', g.bucket_id, 'path', g.name, 'bytes', g.bytes, 'kind', g.kind, 'stored_at', g.stored_at, 'unused_since', g.unused_since),
         'nothing pointed at this file for more than 48 hours'
    from gone g;
  get diagnostics v_deleted = row_count;
  delete from private.storage_cleanup_claims where true;   -- still in storage: released, a later run may take it again
  get diagnostics v_left = row_count;
  return jsonb_build_object('deleted', v_deleted, 'not_deleted', v_left);
end;
$$;

create or replace function public.storage_cleanup_claim(p_limit integer default 50)
returns table (bucket_id text, name text)
language plpgsql security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  perform pg_advisory_xact_lock(hashtext('storage_cleanup'));
  if exists (select 1 from private.storage_cleanup_claims c where c.claimed_at > now() - interval '10 minutes') then
    return;   -- another run is at work
  end if;
  perform public.storage_cleanup_settle();   -- an earlier run that died: record what it deleted, even when the switch is off by now
  if not private.storage_cleanup_enabled() then
    return;
  end if;
  return query
    insert into private.storage_cleanup_claims (bucket_id, name, bytes, kind, stored_at, unused_since)
    select c.bucket_id, c.name, c.bytes, c.kind, c.stored_at, u.first_seen
      from private.storage_cleanup_candidates() c
      join private.storage_unused_files u on u.bucket_id = c.bucket_id and u.name = c.name
     order by c.stored_at, c.bucket_id, c.name
     limit least(greatest(coalesce(p_limit, 50), 0), 50)
    returning storage_cleanup_claims.bucket_id, storage_cleanup_claims.name;
end;
$$;

create or replace function private.storage_cleanup_kick()
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_url text;
  v_secret text;
begin
  perform private.storage_note_unused();   -- also while the switch is off: it only writes down
  if not private.storage_cleanup_enabled() then
    return false;
  end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'storage_cleanup_url';
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'storage_cleanup_secret';
  if v_url is null or v_secret is null then
    return false;
  end if;
  perform net.http_post(url := v_url, body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cleanup-secret', v_secret), timeout_milliseconds := 60000);
  return true;
end;
$$;
