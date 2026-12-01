-- 0090: worker Ratings & Reviews (stars only) and voluntary account closure.
--
-- Owner decisions (1 Dec 2026):
--   * A worker may now SEE the stars customers gave them, never the customers: no comments, no names, no phone, plot or
--     address, no job title, code or id. Only the review month and year, the three star scores, the hire-again answer
--     and the broad trade (category) are returned. Hidden reviews (staff removed them) are never returned. The reviews
--     table, its row-level security and its grants are NOT changed: the worker reads through my_reviews() only.
--   * A worker can ask DHA to close their account. It reuses worker_requests (a new kind 'deactivation', a new status
--     'withdrawn'): no new table. Staff see what blocks it (active jobs, dues owed, payments waiting) and the open reports,
--     then approve or decline. Approval refuses while any job is active or any money is owed or waiting.
--   * A closed account is a SUSPENDED account with profiles.closed_at set, so every existing lock (the apps, RLS, push,
--     job matching, quote acceptance) already applies. closed_at tells voluntary closure apart from a disciplinary
--     suspension in both apps and the admin portal. Reactivating clears it (a trigger) and is audited.
--   * Nothing is deleted: jobs, quotes, reviews, reports, dues, payments and audit rows all stay.
--
-- Objects added or changed:
--   column   profiles.closed_at (+ trigger private.profiles_closure_reset, check closed_at only while suspended)
--   replaced private.account_notices (a closure sends its own notice instead of "suspended")
--   changed  worker_requests: kind check gains 'deactivation', status check gains 'withdrawn'
--   new      public.my_reviews(integer, integer)
--   new      public.submit_deactivation_request(text), public.withdraw_deactivation_request()
--   new      public.admin_deactivation_check(uuid), public.admin_deactivation_decide(uuid, text, text)
--   new      public.admin_user_closure(uuid)
--   replaced public.my_requests, public.admin_requests_list, public.admin_requests_counts, public.admin_users_list

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Closed accounts
-- ---------------------------------------------------------------------------------------------------------------
alter table public.profiles add column closed_at timestamptz;
alter table public.profiles
  add constraint profiles_closed_only_when_suspended check (closed_at is null or account_status = 'suspended');

-- Reactivating a closed account clears the marker and leaves its own audit row (the reactivation itself is audited by
-- admin_set_account_status or by the expiry sweep).
create function private.profiles_closure_reset()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.closed_at is not null and new.account_status = 'active' then
    new.closed_at := null;
    insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
    values (auth.uid(), 'account_closure_reversed', 'profiles', new.id::text,
            jsonb_build_object('closed_at', old.closed_at), jsonb_build_object('account_status', 'active'));
  end if;
  return new;
end;
$$;
revoke all on function private.profiles_closure_reset() from public, anon, authenticated;

create trigger profiles_closure_reset
  before update of account_status on public.profiles
  for each row when (old.closed_at is not null and new.account_status = 'active')
  execute function private.profiles_closure_reset();

-- A closure sends its own plain notice (written by admin_deactivation_decide), not the disciplinary "suspended" one.
create or replace function private.account_notices() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.account_status = 'suspended' and old.account_status is distinct from 'suspended' then
    if new.closed_at is null then
      perform private.notify(new.id, 'account_suspended', null,
        jsonb_build_object('message', new.suspension_reason, 'until', new.suspended_until));
    end if;
  elsif old.account_status = 'suspended' and new.account_status = 'active' then
    perform private.notify(new.id, 'account_reactivated', null,
      jsonb_build_object('expired', coalesce(old.suspended_until <= now(), false)));
  end if;
  return null;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. worker_requests: the closure request
-- ---------------------------------------------------------------------------------------------------------------
alter table public.worker_requests drop constraint worker_requests_kind_check;
alter table public.worker_requests add constraint worker_requests_kind_check
  check (kind in ('support', 'document', 'name_change', 'phone_change', 'deactivation'));
alter table public.worker_requests drop constraint worker_requests_status_check;
alter table public.worker_requests add constraint worker_requests_status_check
  check (status in ('open', 'done', 'approved', 'rejected', 'withdrawn'));

-- The worker's own list now also carries the closure request (the apps filter by kind).
create or replace function public.my_requests(p_limit integer default 30)
returns table (id uuid, kind text, status text, subject text, body text, doc_type public.document_type,
               staff_reply text, created_at timestamptz, decided_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('worker', false);
begin
  return query
    select r.id, r.kind, r.status, r.subject, r.body, r.doc_type, r.staff_reply, r.created_at, r.decided_at
      from public.worker_requests r
     where r.worker_id = v_uid and r.kind in ('support', 'document', 'deactivation')
     order by r.created_at desc
     limit least(greatest(coalesce(p_limit, 30), 1), 100);
end;
$$;

create function public.submit_deactivation_request(p_reason text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('worker', false);
  v_reason text := btrim(coalesce(p_reason, ''));
  v_id uuid;
begin
  if char_length(v_reason) < 5 or char_length(v_reason) > 500 then
    raise exception 'tell DHA why in 5 to 500 characters';
  end if;
  if exists (select 1 from public.worker_requests where worker_id = v_uid and kind = 'deactivation' and status = 'open') then
    raise exception 'you already asked to close your account; wait for DHA or withdraw it first';
  end if;
  if (select count(*) from public.worker_requests where worker_id = v_uid and kind = 'deactivation' and created_at > now() - interval '30 days') >= 3 then
    raise exception 'you asked 3 times this month; contact DHA support';
  end if;
  insert into public.worker_requests (worker_id, kind, subject, body)
  values (v_uid, 'deactivation', 'Close my account', v_reason) returning id into v_id;
  insert into public.audit_log (actor_id, action, table_name, record_id, reason)
  values (v_uid, 'closure_requested', 'worker_requests', v_id::text, left(v_reason, 200));
  return v_id;
end;
$$;

create function public.withdraw_deactivation_request()
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('worker', false);
  v_id uuid;
begin
  update public.worker_requests set status = 'withdrawn', decided_at = now()
   where worker_id = v_uid and kind = 'deactivation' and status = 'open'
  returning id into v_id;
  if v_id is null then
    raise exception 'there is no waiting closure request';
  end if;
  insert into public.audit_log (actor_id, action, table_name, record_id)
  values (v_uid, 'closure_withdrawn', 'worker_requests', v_id::text);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Staff: the requests list knows the new kind (same behaviour as 0067 otherwise)
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.admin_requests_list(p_kind text default null, p_status text default 'open', p_limit integer default 25, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_kind is not null and p_kind not in ('support', 'document', 'name_change', 'phone_change', 'changes', 'deactivation') then
    raise exception 'unknown kind';
  end if;
  if p_status is not null and p_status not in ('open', 'closed') then
    raise exception 'status must be open or closed';
  end if;
  with m as (
    select r.*, p.full_name as worker_name, p.phone as worker_phone
      from public.worker_requests r join public.profiles p on p.id = r.worker_id
     where (p_kind is null or r.kind = p_kind or (p_kind = 'changes' and r.kind in ('name_change', 'phone_change')))
       and (p_status is null or (p_status = 'open' and r.status = 'open') or (p_status = 'closed' and r.status <> 'open'))
  ), pg as (
    select * from m order by (status = 'open') desc, created_at desc, id limit v_limit offset v_offset
  )
  select (select count(*) from m),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', pg.id, 'worker_id', pg.worker_id, 'worker_name', pg.worker_name, 'worker_phone', pg.worker_phone,
           'kind', pg.kind, 'status', pg.status, 'subject', pg.subject, 'body', pg.body, 'doc_type', pg.doc_type,
           'storage_path', pg.storage_path, 'old_value', pg.old_value, 'new_value', pg.new_value,
           'staff_reply', pg.staff_reply, 'created_at', pg.created_at, 'decided_at', pg.decided_at)
           order by (pg.status = 'open') desc, pg.created_at desc, pg.id), '[]'::jsonb)
    into v_total, v_rows from pg;
  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;

create or replace function public.admin_requests_counts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  return (select jsonb_build_object(
    'open', count(*) filter (where status = 'open'),
    'support', count(*) filter (where status = 'open' and kind = 'support'),
    'document', count(*) filter (where status = 'open' and kind = 'document'),
    'changes', count(*) filter (where status = 'open' and kind in ('name_change', 'phone_change')),
    'deactivation', count(*) filter (where status = 'open' and kind = 'deactivation'))
    from public.worker_requests);
end;
$$;

-- What the staff screen shows next to a closure request, and the reason an approval would be refused. Active = a job
-- still to do or still to be paid for (scheduled, in progress, completed but cash not recorded, disputed). Open reports
-- are shown for staff to weigh; they do not block a closure.
create function private.closure_facts(p_worker uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_dues jsonb := private.dues_summary(p_worker);
  v_owed integer := coalesce((v_dues ->> 'owed')::integer, 0);
  v_pending_n integer := coalesce((v_dues ->> 'pending_count')::integer, 0);
  v_pending_total integer := coalesce((v_dues ->> 'pending_total')::integer, 0);
  v_jobs jsonb;
  v_jobs_n integer;
  v_reports jsonb;
  v_reports_n integer;
  v_blockers text[] := '{}';
begin
  select count(*), coalesce(jsonb_agg(jsonb_build_object('code', x.code, 'title', x.title, 'status', x.status) order by x.updated_at desc)
                              filter (where x.rn <= 5), '[]'::jsonb)
    into v_jobs_n, v_jobs
    from (select j.code, j.title, j.status, j.updated_at, row_number() over (order by j.updated_at desc) as rn
            from public.jobs j
           where j.accepted_worker_id = p_worker and j.status in ('scheduled', 'in_progress', 'completed', 'disputed')) x;
  select count(*), coalesce(jsonb_agg(jsonb_build_object('code', y.code, 'kind', y.kind, 'status', y.status) order by y.created_at desc)
                              filter (where y.rn <= 5), '[]'::jsonb)
    into v_reports_n, v_reports
    from (select r.code, r.kind, r.status, r.created_at, row_number() over (order by r.created_at desc) as rn
            from public.reports r where r.against_id = p_worker and r.status <> 'resolved') y;
  if v_jobs_n > 0 then v_blockers := array_append(v_blockers, 'active_jobs'); end if;
  if v_owed > 0 then v_blockers := array_append(v_blockers, 'dues_owed'); end if;
  if v_pending_n > 0 then v_blockers := array_append(v_blockers, 'payments_pending'); end if;
  return jsonb_build_object(
    'owed', v_owed, 'pending_payments', v_pending_n, 'pending_total', v_pending_total,
    'active_jobs', v_jobs_n, 'active_job_list', v_jobs,
    'open_reports', v_reports_n, 'open_report_list', v_reports,
    'blockers', to_jsonb(v_blockers), 'can_approve', cardinality(v_blockers) = 0);
end;
$$;
revoke all on function private.closure_facts(uuid) from public, anon, authenticated;

create function public.admin_deactivation_check(p_request uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_r public.worker_requests;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  select * into v_r from public.worker_requests where id = p_request and kind = 'deactivation';
  if not found then
    raise exception 'request not found';
  end if;
  return private.closure_facts(v_r.worker_id);
end;
$$;

create function public.admin_deactivation_decide(p_id uuid, p_decision text, p_reason text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_r public.worker_requests;
  v_facts jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_decision not in ('approve', 'reject') then
    raise exception 'choose approve or reject';
  end if;
  if p_decision = 'reject' and (v_reason is null or char_length(v_reason) < 3) then
    raise exception 'write the reason for the worker (at least 3 characters)';
  end if;
  if v_reason is not null and char_length(v_reason) > 500 then
    raise exception 'the reason is too long';
  end if;
  select * into v_r from public.worker_requests where id = p_id and kind = 'deactivation' for update;
  if not found then
    raise exception 'request not found';
  end if;
  if v_r.status <> 'open' then
    raise exception 'this request was already decided or withdrawn';
  end if;

  if p_decision = 'reject' then
    update public.worker_requests set status = 'rejected', staff_reply = v_reason, decided_by = v_uid, decided_at = now() where id = p_id;
    perform private.notify(v_r.worker_id, 'staff_message', null,
      jsonb_build_object('text', 'DHA did not close your account: ' || v_reason));
    insert into public.audit_log (actor_id, action, table_name, record_id, reason)
    values (v_uid, 'closure_declined', 'worker_requests', p_id::text, v_reason);
    return;
  end if;

  -- Approve: lock the account, then check again at this moment (a job or payment may have changed since the screen loaded).
  perform 1 from public.profiles where id = v_r.worker_id and role = 'worker' for update;
  if not found then
    raise exception 'no such worker';
  end if;
  if exists (select 1 from public.profiles where id = v_r.worker_id and account_status = 'suspended') then
    raise exception 'this account is already suspended; lift or keep that first';
  end if;
  v_facts := private.closure_facts(v_r.worker_id);
  if not (v_facts ->> 'can_approve')::boolean then
    raise exception 'cannot close yet: %', (select string_agg(case b
        when 'active_jobs' then (v_facts ->> 'active_jobs') || ' active job(s)'
        when 'dues_owed' then 'Rs ' || (v_facts ->> 'owed') || ' owed'
        else (v_facts ->> 'pending_payments') || ' payment(s) waiting for confirmation' end, ', ')
      from jsonb_array_elements_text(v_facts -> 'blockers') b);
  end if;

  update public.profiles
     set account_status = 'suspended', suspended_at = now(), suspended_until = null,
         suspension_reason = 'Closed at the worker''s request', closed_at = now()
   where id = v_r.worker_id;
  update public.worker_requests set status = 'approved', staff_reply = v_reason, decided_by = v_uid, decided_at = now() where id = p_id;
  perform private.notify(v_r.worker_id, 'staff_message', null,
    jsonb_build_object('text', 'DHA has closed your account as you asked.' || coalesce(' ' || v_reason, '')));
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'closure_approved', 'worker_requests', p_id::text,
          jsonb_build_object('worker_id', v_r.worker_id), jsonb_build_object('facts', v_facts - 'active_job_list' - 'open_report_list'), v_reason);
end;
$$;

-- The closure marker for the admin person page (kept separate so the large detail function stays untouched).
create function public.admin_user_closure(p_profile uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  return (select jsonb_build_object('closed_at', p.closed_at,
            'request_id', (select r.id from public.worker_requests r
                            where r.worker_id = p.id and r.kind = 'deactivation' and r.status = 'approved'
                            order by r.decided_at desc limit 1))
            from public.profiles p where p.id = p_profile);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 4. Staff people list: shows and filters closed accounts apart from suspensions (same signature as 0089)
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.admin_users_list(
  p_role public.user_role,
  p_state text default 'all',
  p_phase smallint default null,
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_like text;
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_role not in ('worker', 'resident') then
    raise exception 'role must be worker or resident';
  end if;
  if p_state is null or p_state not in ('all', 'active', 'suspended', 'closed', 'open_reports') then
    raise exception 'state must be all, active, suspended, closed or open_reports';
  end if;
  v_like := private.like_pattern(p_search);

  with m as (
    select p.id, p.code, p.full_name, p.phone, p.account_status, p.closed_at, p.created_at,
           (select count(*) from public.reports r where r.against_id = p.id and r.status <> 'resolved') as open_reports
      from public.profiles p
     where p.role = p_role and p.verification_status = 'approved'
       and (p_state = 'all' or (p_state = 'active' and p.account_status = 'active')
            or (p_state = 'suspended' and p.account_status = 'suspended' and p.closed_at is null)
            or (p_state = 'closed' and p.closed_at is not null)
            or (p_state = 'open_reports' and exists (select 1 from public.reports r where r.against_id = p.id and r.status <> 'resolved')))
       and (v_like is null or p.full_name ilike v_like or p.phone ilike v_like or p.cnic ilike v_like or p.code ilike v_like)
       and (p_phase is null
            or (p_role = 'worker' and exists (select 1 from public.worker_areas wa where wa.worker_id = p.id and wa.phase = p_phase))
            or (p_role = 'resident' and exists (select 1 from public.addresses a where a.resident_id = p.id and a.phase = p_phase)))
  ), pg as (
    select * from m order by full_name, id limit v_limit offset v_offset
  )
  select (select count(*) from m),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', pg.id, 'code', pg.code, 'full_name', pg.full_name, 'phone', pg.phone, 'account_status', pg.account_status,
           'closed_at', pg.closed_at, 'open_reports', pg.open_reports,
           'categories', (select string_agg(c.name, ', ' order by c.sort) from public.worker_categories wc
                            join public.categories c on c.id = wc.category_id where wc.worker_id = pg.id),
           'phases', case when p_role = 'worker'
                          then (select coalesce(jsonb_agg(wa.phase order by wa.phase), '[]'::jsonb) from public.worker_areas wa where wa.worker_id = pg.id)
                          else (select coalesce(jsonb_agg(distinct a.phase), '[]'::jsonb) from public.addresses a where a.resident_id = pg.id) end,
           'rating_avg', (select wd.rating_avg from public.worker_details wd where wd.profile_id = pg.id),
           'rating_count', (select wd.rating_count from public.worker_details wd where wd.profile_id = pg.id),
           'jobs_count', case when p_role = 'worker'
                              then (select wd.jobs_done from public.worker_details wd where wd.profile_id = pg.id)
                              else (select count(*) from public.jobs j where j.resident_id = pg.id and j.status <> 'draft') end)
           order by pg.full_name, pg.id), '[]'::jsonb)
    into v_total, v_rows
    from pg;

  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 5. Ratings & Reviews for the worker: stars only
-- ---------------------------------------------------------------------------------------------------------------
-- The caller's own reviews, newest first, with a summary. Returned per review: the id of the review itself (an opaque key,
-- not a job id), the month it was written (first day of that month), the three star scores, their average, the hire-again
-- answer and the broad trade. NEVER returned: the comment, the customer's id, name, phone or address, the job's id, code,
-- title or exact date, and any review staff have hidden. The summary is worked out from the same visible reviews, so it
-- matches the rating on the profile.
create function public.my_reviews(p_limit integer default 20, p_offset integer default 0)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('worker', false);
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_summary jsonb;
  v_rows jsonb;
begin
  select jsonb_build_object(
           'count', count(*),
           'average', round(avg((r.behaviour + r.completeness + r.quality) / 3.0), 2),
           'behaviour', round(avg(r.behaviour), 2),
           'completeness', round(avg(r.completeness), 2),
           'quality', round(avg(r.quality), 2),
           'hire_again_yes', count(*) filter (where r.hire_again))
    into v_summary
    from public.reviews r where r.worker_id = v_uid and r.hidden_at is null;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', x.id, 'month', x.month, 'behaviour', x.behaviour, 'completeness', x.completeness, 'quality', x.quality,
           'score', x.score, 'hire_again', x.hire_again, 'category', x.category) order by x.created_at desc, x.id), '[]'::jsonb)
    into v_rows
    from (select r.id, r.created_at, (date_trunc('month', r.created_at at time zone 'Asia/Karachi'))::date as month,
                 r.behaviour, r.completeness, r.quality, round((r.behaviour + r.completeness + r.quality) / 3.0, 2) as score,
                 r.hire_again, c.name as category
            from public.reviews r
            join public.jobs j on j.id = r.job_id
            join public.categories c on c.id = j.category_id
           where r.worker_id = v_uid and r.hidden_at is null
           order by r.created_at desc, r.id
           limit v_limit offset v_offset) x;

  return jsonb_build_object('summary', v_summary, 'rows', v_rows);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- 6. Least privilege: nothing here is open to PUBLIC or anon
-- ---------------------------------------------------------------------------------------------------------------
revoke all on function public.my_reviews(integer, integer) from public, anon;
grant execute on function public.my_reviews(integer, integer) to authenticated;

revoke all on function public.submit_deactivation_request(text) from public, anon;
grant execute on function public.submit_deactivation_request(text) to authenticated;
revoke all on function public.withdraw_deactivation_request() from public, anon;
grant execute on function public.withdraw_deactivation_request() to authenticated;

revoke all on function public.admin_deactivation_check(uuid) from public, anon;
grant execute on function public.admin_deactivation_check(uuid) to authenticated;
revoke all on function public.admin_deactivation_decide(uuid, text, text) from public, anon;
grant execute on function public.admin_deactivation_decide(uuid, text, text) to authenticated;
revoke all on function public.admin_user_closure(uuid) from public, anon;
grant execute on function public.admin_user_closure(uuid) to authenticated;
