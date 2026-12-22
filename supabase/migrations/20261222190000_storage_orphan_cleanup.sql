-- Migration 0140: a safe way to delete stored files nothing points at. SHIPS OFF: nothing is deleted until the switch is on.
--
-- Why (owner brief, 22 Dec 2026): 0137 only lists such files. This adds the deletion, for job-media, dues-proof and worker-media only.
-- identity and report-media stay out (private.storage_orphans never lists them): evidence, looked at by hand.
--
-- SQL alone cannot do it: storage refuses "delete from storage.objects" (trigger protect_objects_delete), and a forced delete would remove
-- the row and leave the file itself in the bucket. So the database decides, and the Edge Function storage-cleanup deletes through the Storage API:
--   1. cron dw-storage-cleanup, 03:10 Karachi -> private.storage_cleanup_kick(): does nothing while the switch is off or Vault is not set
--   2. the function calls storage_cleanup_claim(): at most 50 files, each written down in storage_cleanup_claims BEFORE anything is deleted
--   3. the function removes them through the Storage API
--   4. storage_cleanup_settle(): the database looks for itself which files are gone, and writes ONE audit row per deleted file. If the function dies
--      between 3 and 4, the next run settles first, so no deletion goes unrecorded. A file that is still there is simply released.
--
-- Switch: app_settings.storage_orphan_cleanup_enabled = false (OFF). No screen changes it: the database owner does (docs/SECURITY.md section 32).
-- Vault: storage_cleanup_url, storage_cleanup_secret (not set anywhere today; without them the cron does nothing even when the switch is on).
--
-- Bills: a bill the worker REPLACED is evidence, but 0137 cannot tell it from an abandoned upload. From now on the old path is kept in
-- storage_kept_files and never deleted. Bills stored before this migration have no such record, so they are never deleted either.

insert into public.app_settings (key, value, description) values
  ('storage_orphan_cleanup_enabled', 'false'::jsonb,
   'Delete stored files nothing points at (job photos, payment screenshots, profile media; older than 48 hours; at most 50 a night). OFF by default.')
on conflict (key) do nothing;

create table private.storage_cleanup_claims (
  bucket_id  text not null,
  name       text not null,
  bytes      bigint not null,
  kind       text not null,
  stored_at  timestamptz not null,
  claimed_at timestamptz not null default now(),
  primary key (bucket_id, name)
);
create table private.storage_kept_files (
  path    text primary key,
  reason  text not null,
  kept_at timestamptz not null default now()
);
create table private.storage_cleanup_state (
  only_row   boolean primary key default true check (only_row),
  bills_since timestamptz not null default now()   -- a bill stored before this moment is never deleted
);
insert into private.storage_cleanup_state default values;
alter table private.storage_cleanup_claims enable row level security;
alter table private.storage_kept_files enable row level security;
alter table private.storage_cleanup_state enable row level security;
revoke all on private.storage_cleanup_claims, private.storage_kept_files, private.storage_cleanup_state from public, anon, authenticated, service_role;

-- A bill that is replaced or taken off a quote or job stays as evidence.
create function private.keep_replaced_bill()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into private.storage_kept_files (path, reason) values (ltrim(old.material_bill_path, '/'), 'replaced bill') on conflict (path) do nothing;
  return null;
end;
$$;
revoke all on function private.keep_replaced_bill() from public, anon, authenticated, service_role;
create trigger quotes_keep_replaced_bill after update of material_bill_path on public.quotes
  for each row when (old.material_bill_path is not null and new.material_bill_path is distinct from old.material_bill_path)
  execute function private.keep_replaced_bill();
create trigger jobs_keep_replaced_bill after update of material_bill_path on public.jobs
  for each row when (old.material_bill_path is not null and new.material_bill_path is distinct from old.material_bill_path)
  execute function private.keep_replaced_bill();

create function private.storage_cleanup_enabled()
returns boolean
language sql stable security definer set search_path = ''
as $$
  -- only the JSON value true switches it on: a missing row, "true" as text or anything else means OFF
  select coalesce((select s.value = 'true'::jsonb from public.app_settings s where s.key = 'storage_orphan_cleanup_enabled'), false);
$$;

-- What may be deleted: the 0137 list without evidence.
create function private.storage_cleanup_candidates()
returns table (bucket_id text, name text, bytes bigint, stored_at timestamptz, kind text)
language sql stable security definer set search_path = ''
as $$
  select o.bucket_id, o.name, o.bytes, o.stored_at, o.kind
    from private.storage_orphans() o
   where o.bucket_id in ('job-media', 'dues-proof', 'worker-media')
     and not exists (select 1 from private.storage_kept_files k where k.path = o.name)
     and (o.kind <> 'bill' or o.stored_at >= (select s.bills_since from private.storage_cleanup_state s));
$$;

create function public.storage_cleanup_settle()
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
         jsonb_build_object('bucket', g.bucket_id, 'path', g.name, 'bytes', g.bytes, 'kind', g.kind, 'stored_at', g.stored_at),
         'nothing pointed at this file for more than 48 hours'
    from gone g;
  get diagnostics v_deleted = row_count;
  delete from private.storage_cleanup_claims where true;   -- still in storage: released, a later run may take it again
  get diagnostics v_left = row_count;
  return jsonb_build_object('deleted', v_deleted, 'not_deleted', v_left);
end;
$$;

create function public.storage_cleanup_claim(p_limit integer default 50)
returns table (bucket_id text, name text)
language plpgsql security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  perform pg_advisory_xact_lock(hashtext('storage_cleanup'));
  perform public.storage_cleanup_settle();   -- an earlier run that died: record what it deleted, even when the switch is off by now
  if not private.storage_cleanup_enabled() then
    return;
  end if;
  return query
    insert into private.storage_cleanup_claims (bucket_id, name, bytes, kind, stored_at)
    select c.bucket_id, c.name, c.bytes, c.kind, c.stored_at
      from private.storage_cleanup_candidates() c
     order by c.stored_at, c.bucket_id, c.name
     limit least(greatest(coalesce(p_limit, 50), 0), 50)
    returning storage_cleanup_claims.bucket_id, storage_cleanup_claims.name;
end;
$$;

create function public.storage_cleanup_secret_matches(p_secret text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(p_secret, '') <> '' and exists (
    select 1 from vault.decrypted_secrets where name = 'storage_cleanup_secret' and decrypted_secret = p_secret);
$$;

create function private.storage_cleanup_kick()
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_url text;
  v_secret text;
begin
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

revoke all on function private.storage_cleanup_enabled(), private.storage_cleanup_candidates(), private.storage_cleanup_kick()
  from public, anon, authenticated, service_role;
revoke all on function public.storage_cleanup_settle(), public.storage_cleanup_claim(integer), public.storage_cleanup_secret_matches(text)
  from public, anon, authenticated;
grant execute on function public.storage_cleanup_settle(), public.storage_cleanup_claim(integer), public.storage_cleanup_secret_matches(text) to service_role;

select cron.schedule('dw-storage-cleanup', '10 22 * * *', 'select private.storage_cleanup_kick();');
