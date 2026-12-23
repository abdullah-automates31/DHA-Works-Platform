-- 0148: four admin portal repairs (29 Dec 2026).
--
-- 1. A phone number is found the way staff type it. Numbers are stored as +92..., so a search for 0300 1234567 found nobody
--    on Users, the verification queues, Dues and the helpline log; and a part of a number (0300) found nobody in Ctrl+K.
-- 2. A decision counts only for the application that was on the screen. admin_verification_detail returns a "version" of
--    everything staff check; admin_decide_verification refuses when it changed meanwhile. A document check names the upload it
--    was made on in the same way.
-- 3. An HQ visit can no longer block an application for good. Asking for changes or rejecting closes a visit that is still
--    scheduled; only an application that is in "Visit HQ" now needs its visit recorded before approval.
-- 4. The payment note and a category refuse an old page, like the other settings (0132), and the "at least one stays on"
--    checks of categories and phases take turns, so two admins cannot switch off the last two together.
--
-- Every new parameter has a default, so a portal page that is still open keeps working. The functions are the current
-- definitions with only the changes named above.

-- 1. Phone search ----------------------------------------------------------------------------------------------------
-- The digits to look for in private.national_phone(stored number), or null when the text is not (part of) a phone number.
create function private.phone_search(p text)
returns text
language sql immutable set search_path = ''
as $$
  select case when length(n) >= 3 then n end
    from (select ltrim(case when d like '0092%' then substr(d, 5)
                            when d like '92%' and (t like '+%' or length(d) >= 12) then substr(d, 3)
                            else d end, '0') as n
            from (select t, regexp_replace(t, '\D', '', 'g') as d from (select btrim(coalesce(p, '')) as t) a) b
           where t ~ '^[+]?[0-9 ()-]+$' and length(d) >= 4) c;
$$;
revoke all on function private.phone_search(text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_quick_search(p_q text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_q text := left(btrim(coalesce(p_q, '')), 60);
  v_like text;
  v_phone text;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if length(v_q) < 2 then
    return jsonb_build_object('jobs', '[]'::jsonb, 'workers', '[]'::jsonb, 'residents', '[]'::jsonb);
  end if;
  v_like := '%' || replace(replace(replace(v_q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  v_phone := private.phone_search(v_q);

  return jsonb_build_object(
    'jobs', (select coalesce(jsonb_agg(to_jsonb(r) order by r.exact desc, r.updated_at desc), '[]'::jsonb) from (
               select j.id, j.code, j.title, j.status::text as status, j.phase, (upper(j.code) = upper(v_q)) as exact, j.updated_at
                 from public.jobs j
                where j.status <> 'draft'
                  and (j.code ilike v_like or j.title ilike v_like)
                order by (upper(j.code) = upper(v_q)) desc, j.updated_at desc
                limit 5) r),
    'workers', (select coalesce(jsonb_agg(to_jsonb(r) order by r.exact desc, r.name), '[]'::jsonb) from (
                  select p.id, p.code, coalesce(p.full_name, 'Worker') as name, p.phone, p.verification_status::text as verification,
                         p.account_status::text as account, (upper(p.code) = upper(v_q)) as exact
                    from public.profiles p
                   where p.role = 'worker'
                     and (p.full_name ilike v_like or p.code ilike v_like or (v_phone is not null and private.national_phone(p.phone) like '%' || v_phone || '%'))
                   order by (upper(p.code) = upper(v_q)) desc, p.full_name
                   limit 5) r),
    'residents', (select coalesce(jsonb_agg(to_jsonb(r) order by r.exact desc, r.name), '[]'::jsonb) from (
                    select p.id, p.code, coalesce(p.full_name, 'Resident') as name, p.phone, p.verification_status::text as verification,
                           p.account_status::text as account, (upper(p.code) = upper(v_q)) as exact
                      from public.profiles p
                     where p.role = 'resident'
                       and (p.full_name ilike v_like or p.code ilike v_like or (v_phone is not null and private.national_phone(p.phone) like '%' || v_phone || '%'))
                     order by (upper(p.code) = upper(v_q)) desc, p.full_name
                     limit 5) r)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_users_list(p_role user_role, p_state text DEFAULT 'all'::text, p_phase smallint DEFAULT NULL::smallint, p_search text DEFAULT NULL::text, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_like text;
  v_phone text := private.phone_search(p_search);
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
       and (v_like is null or p.full_name ilike v_like or p.phone ilike v_like or (v_phone is not null and private.national_phone(p.phone) like '%' || v_phone || '%') or p.cnic ilike v_like or p.code ilike v_like)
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
$function$;

CREATE OR REPLACE FUNCTION public.admin_verification_queue(p_role user_role, p_status verification_status, p_search text DEFAULT NULL::text, p_filter smallint DEFAULT NULL::smallint, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_like text := null;
  v_phone text := private.phone_search(p_search);
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_role not in ('worker', 'resident') then
    raise exception 'role must be worker or resident';
  end if;
  if nullif(btrim(coalesce(p_search, '')), '') is not null then
    if char_length(p_search) > 80 then
      raise exception 'search is too long';
    end if;
    v_like := '%' || replace(replace(replace(btrim(p_search), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  with m as (
    select p.id, p.code, p.full_name, p.phone, p.email, p.cnic, coalesce(p.verification_updated_at, p.created_at) as waiting_since
    from public.profiles p
    where p.role = p_role and p.verification_status = p_status
      and (v_like is null or p.full_name ilike v_like or p.cnic ilike v_like or p.phone ilike v_like or (v_phone is not null and private.national_phone(p.phone) like '%' || v_phone || '%') or p.code ilike v_like
           or (p_role = 'resident' and exists (select 1 from public.addresses a where a.resident_id = p.id
                                               and (a.lane ilike v_like or a.plot_no ilike v_like))))
      and (p_filter is null
           or (p_role = 'worker' and exists (select 1 from public.worker_categories wc where wc.worker_id = p.id and wc.category_id = p_filter))
           or (p_role = 'resident' and exists (select 1 from public.addresses a where a.resident_id = p.id and a.phase = p_filter)))
  ), pg as (
    select * from m order by waiting_since, id limit v_limit offset v_offset
  )
  select (select count(*) from m),
         coalesce(jsonb_agg(
           jsonb_build_object(
             'id', pg.id, 'code', pg.code, 'full_name', pg.full_name, 'phone', pg.phone, 'email', pg.email, 'waiting_since', pg.waiting_since,
             'documents', (select coalesce(jsonb_agg(d.doc_type order by d.doc_type), '[]'::jsonb)
                             from public.verification_documents d where d.profile_id = pg.id),
             'flags', jsonb_build_object(
               'doc_issues', (select count(*) from private.verification_doc_state(pg.id) s
                               where s.verdict in ('invalid', 'needs_resubmission') and not s.stale),
               'duplicate', pg.cnic is not null and exists (select 1 from public.profiles o where o.cnic = pg.cnic and o.id <> pg.id),
               'hq_visit_at', (select h.scheduled_for from public.verification_hq_visits h where h.profile_id = pg.id and h.status = 'scheduled')),
             'extra', case when p_role = 'worker' then
               jsonb_build_object(
                 'categories', (select coalesce(jsonb_agg(c.name order by c.sort), '[]'::jsonb)
                                  from public.worker_categories wc join public.categories c on c.id = wc.category_id
                                 where wc.worker_id = pg.id),
                 'phases', (select coalesce(jsonb_agg(wa.phase order by wa.phase), '[]'::jsonb)
                              from public.worker_areas wa where wa.worker_id = pg.id),
                 'references', (select count(*) from public.worker_references r2 where r2.worker_id = pg.id),
                 'has_voice', exists (select 1 from public.worker_details w where w.profile_id = pg.id and w.voice_intro_path is not null))
             else
               jsonb_build_object(
                 'address', (select jsonb_build_object('phase', a.phase, 'lane', a.lane, 'plot_no', a.plot_no)
                               from public.addresses a where a.resident_id = pg.id
                              order by a.is_default desc, a.created_at limit 1))
             end)
           order by pg.waiting_since, pg.id), '[]'::jsonb)
    into v_total, v_rows
  from pg;

  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_dues_list(p_tab text DEFAULT 'all'::text, p_search text DEFAULT NULL::text, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tab text := coalesce(p_tab, 'all');
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_q text := nullif(btrim(coalesce(p_search, '')), '');
  v_like text;
  v_phone text := private.phone_search(p_search);
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if v_tab not in ('pending', 'overdue', 'owing', 'suspended', 'all') then
    raise exception 'unknown list';
  end if;
  v_like := case when v_q is null then null
                 else '%' || replace(replace(replace(left(v_q, 80), '\', '\\'), '%', '\%'), '_', '\_') || '%' end;

  with l as (
    select w.worker_id, w.owed, w.overdue, w.next_due_at, w.overdue_since, w.paid_total, w.pending_total, w.pending_count,
           p.full_name, p.phone, p.account_status
      from private.dues_workers(null) w
      join public.profiles p on p.id = w.worker_id and p.role = 'worker'
     where (v_like is null or p.full_name ilike v_like escape '\' or p.phone ilike v_like escape '\' or (v_phone is not null and private.national_phone(p.phone) like '%' || v_phone || '%'))
       and (v_tab = 'all'
            or (v_tab = 'pending' and w.pending_count > 0)
            or (v_tab = 'overdue' and w.overdue > 0)
            or (v_tab = 'owing' and w.owed > 0)
            or (v_tab = 'suspended' and p.account_status = 'suspended'))
  ), pg as (
    select * from l order by l.overdue desc, l.owed desc, l.full_name, l.worker_id limit v_limit offset v_offset
  )
  select (select count(*)::integer from l),
         coalesce((select jsonb_agg(jsonb_build_object('id', x.worker_id, 'name', x.full_name, 'phone', x.phone,
                          'account_status', x.account_status, 'owed', x.owed, 'overdue', x.overdue, 'next_due_at', x.next_due_at,
                          'overdue_since', x.overdue_since, 'pending_count', x.pending_count, 'pending_total', x.pending_total,
                          'paid_total', x.paid_total)
                        order by x.overdue desc, x.owed desc, x.full_name, x.worker_id) from pg x), '[]'::jsonb)
    into v_total, v_rows;
  return jsonb_build_object(
    'total', v_total,
    'rows', v_rows,
    'totals', jsonb_build_object(
      'owed', (select coalesce(sum(w.owed), 0) from private.dues_workers(null) w),
      'overdue', (select coalesce(sum(w.overdue), 0) from private.dues_workers(null) w),
      'pending', (select count(*) from public.dues_payments dp where dp.status = 'pending'),
      'collected_this_month', (select coalesce(sum(dp.amount), 0) from public.dues_payments dp
                                where dp.status = 'confirmed'
                                  and dp.decided_at >= date_trunc('month', now() at time zone 'Asia/Karachi') at time zone 'Asia/Karachi')),
    'pending_payments', coalesce((
      select jsonb_agg(jsonb_build_object('id', dp.id, 'worker_id', dp.worker_id, 'worker_name', p.full_name, 'amount', dp.amount,
                         'method', dp.method, 'reference', dp.reference, 'proof_path', dp.proof_path, 'created_at', dp.created_at,
                         'check', (select jsonb_build_object('verdict', c.verdict, 'reasons', to_jsonb(c.reasons), 'extracted', c.extracted,
                                                             'owed', c.owed, 'engine', c.engine, 'checked_at', c.checked_at)
                                     from public.dues_payment_checks c where c.payment_id = dp.id))
                       order by dp.created_at, dp.id)
        from (select * from public.dues_payments d2 where d2.status = 'pending' order by d2.created_at, d2.id limit 50) dp
        join public.profiles p on p.id = dp.worker_id), '[]'::jsonb),
    'pay_to', coalesce((select s.value #>> '{}' from public.app_settings s where s.key = 'dues_pay_to'), ''));
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_helpline_list(p_range text DEFAULT 'today'::text, p_callback_only boolean DEFAULT false, p_search text DEFAULT NULL::text, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_today timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi';
  v_from timestamptz;
  v_like text;
  v_phone text := private.phone_search(p_search);
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_range is null or p_range not in ('today', 'week', 'all') then
    raise exception 'range must be today, week or all';
  end if;
  v_from := case p_range when 'today' then v_today when 'week' then v_today - interval '6 days' else '-infinity'::timestamptz end;
  v_like := private.like_pattern(p_search);

  with m as (
    select h.*, r.code as report_code
      from public.helpline_calls h left join public.reports r on r.id = h.report_id
     where h.called_at >= v_from
       and (not coalesce(p_callback_only, false) or (h.outcome = 'callback_pending' and h.callback_done_at is null))
       and (v_like is null or h.caller_name ilike v_like or h.caller_phone ilike v_like or (v_phone is not null and private.national_phone(h.caller_phone) like '%' || v_phone || '%') or r.code ilike v_like)
  ), pg as (
    select * from m order by called_at desc, id limit v_limit offset v_offset
  )
  select (select count(*) from m),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', pg.id, 'called_at', pg.called_at, 'caller_name', pg.caller_name, 'caller_phone', pg.caller_phone,
           'caller_role', pg.caller_role, 'reason', pg.reason, 'outcome', pg.outcome, 'notes', pg.notes,
           'report_code', pg.report_code, 'report_id', pg.report_id, 'callback_done_at', pg.callback_done_at)
           order by pg.called_at desc, pg.id), '[]'::jsonb)
    into v_total, v_rows
    from pg;
  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$function$;

-- 2. The application on the screen ---------------------------------------------------------------------------------------
-- A fingerprint of everything staff look at before they decide. Availability is left out: a worker may switch it any time.
create function private.verification_version(p_profile uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select md5(jsonb_build_object(
    'status', p.verification_status, 'changed', extract(epoch from p.verification_updated_at),
    'name', p.full_name, 'phone', p.phone, 'email', p.email, 'cnic', p.cnic, 'born', p.date_of_birth::text,
    'documents', (select jsonb_agg(jsonb_build_array(d.doc_type, d.storage_path, extract(epoch from d.uploaded_at)) order by d.doc_type)
                    from public.verification_documents d where d.profile_id = p.id),
    'worker', (select jsonb_build_array(w.experience_years, w.about, w.voice_intro_path) from public.worker_details w where w.profile_id = p.id),
    'trades', (select jsonb_agg(c.category_id order by c.category_id) from public.worker_categories c where c.worker_id = p.id),
    'areas', (select jsonb_agg(a.phase order by a.phase) from public.worker_areas a where a.worker_id = p.id),
    'references', (select jsonb_agg(jsonb_build_array(r.name, r.phone, r.address) order by r.name, r.phone, r.address)
                     from public.worker_references r where r.worker_id = p.id),
    'addresses', (select jsonb_agg(jsonb_build_array(a.id, a.phase, a.lane, a.plot_no, a.floor) order by a.id)
                    from public.addresses a where a.resident_id = p.id))::text)
    from public.profiles p where p.id = p_profile;
$$;
revoke all on function private.verification_version(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_verification_detail(p_profile uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_p public.profiles;
  v_out jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  select * into v_p from public.profiles where id = p_profile and role in ('worker', 'resident');
  if not found or v_p.verification_status = 'incomplete' then
    raise exception 'no such application';
  end if;

  v_out := jsonb_build_object(
    'id', v_p.id, 'role', v_p.role, 'code', v_p.code, 'full_name', v_p.full_name, 'phone', v_p.phone, 'email', v_p.email,
    'gender', v_p.gender, 'date_of_birth', v_p.date_of_birth,
    'cnic_masked', case when v_p.cnic is null then null else left(v_p.cnic, 5) || '-*******-' || right(v_p.cnic, 1) end,
    'status', v_p.verification_status, 'reason', v_p.verification_reason, 'account_status', v_p.account_status,
    'version', private.verification_version(p_profile),
    'submitted_at', v_p.verification_updated_at, 'created_at', v_p.created_at, 'avatar_path', v_p.avatar_path,
    'documents', (select coalesce(jsonb_agg(jsonb_build_object('type', d.doc_type, 'path', d.storage_path, 'uploaded_at', d.uploaded_at)
                                            order by d.doc_type), '[]'::jsonb)
                    from public.verification_documents d where d.profile_id = p_profile),
    'doc_checks', (select coalesce(jsonb_agg(jsonb_build_object('type', s.doc_type, 'verdict', s.verdict, 'note', s.note,
                                                               'reviewed_at', s.reviewed_at, 'by', s.reviewed_by_name, 'stale', s.stale)), '[]'::jsonb)
                     from private.verification_doc_state(p_profile) s where s.verdict is not null),
    'missing', to_jsonb(private.verification_missing(p_profile)),
    'history', (select coalesce(jsonb_agg(jsonb_build_object('decision', x.decision, 'reason', x.reason, 'decided_at', x.decided_at,
                                                            'decided_by_name', (select full_name from public.profiles where id = x.decided_by))
                                          order by x.decided_at desc), '[]'::jsonb)
                  from public.verification_decisions x where x.profile_id = p_profile),
    'submissions', (select coalesce(jsonb_agg(a.created_at order by a.created_at desc), '[]'::jsonb)
                      from (select created_at from public.audit_log
                             where action = 'submit_for_review' and table_name = 'profiles' and record_id = p_profile::text
                             order by created_at desc limit 20) a),
    'doc_check_log', (select coalesce(jsonb_agg(jsonb_build_object('type', r.doc_type, 'verdict', r.verdict, 'note', r.note, 'at', r.reviewed_at,
                                                                  'by', (select full_name from public.profiles where id = r.reviewed_by))
                                                order by r.reviewed_at desc), '[]'::jsonb)
                        from (select * from public.verification_document_reviews where profile_id = p_profile order by reviewed_at desc limit 50) r),
    'notes', (select coalesce(jsonb_agg(jsonb_build_object('body', n.body, 'at', n.created_at,
                                                          'by', (select full_name from public.profiles where id = n.author_id))
                                        order by n.created_at desc), '[]'::jsonb)
                from (select * from public.verification_notes where profile_id = p_profile order by created_at desc limit 50) n),
    'hq_visits', (select coalesce(jsonb_agg(jsonb_build_object('scheduled_for', h.scheduled_for, 'status', h.status, 'note', h.note,
                                                              'outcome_note', h.outcome_note, 'created_at', h.created_at,
                                                              'created_by', (select full_name from public.profiles where id = h.created_by),
                                                              'recorded_at', h.recorded_at,
                                                              'recorded_by', (select full_name from public.profiles where id = h.recorded_by))
                                            order by h.created_at desc), '[]'::jsonb)
                    from public.verification_hq_visits h where h.profile_id = p_profile),
    'duplicates', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'code', o.code, 'role', o.role, 'full_name', o.full_name,
                                                               'status', o.verification_status, 'account_status', o.account_status,
                                                               'match', case when v_p.cnic is not null and o.cnic = v_p.cnic then 'cnic' else 'phone' end)
                                             order by o.created_at), '[]'::jsonb)
                     from public.profiles o
                    where o.id <> v_p.id and o.role in ('worker', 'resident')
                      and ((v_p.cnic is not null and o.cnic = v_p.cnic) or (v_p.phone is not null and o.phone = v_p.phone))));

  if v_p.role = 'worker' then
    v_out := v_out || jsonb_build_object(
      'worker', (select jsonb_build_object('experience_years', w.experience_years, 'about', w.about, 'voice_intro_path', w.voice_intro_path,
                                           'available_today', w.available_today)
                   from public.worker_details w where w.profile_id = p_profile),
      'categories', (select coalesce(jsonb_agg(c.name order by c.sort), '[]'::jsonb)
                       from public.worker_categories wc join public.categories c on c.id = wc.category_id where wc.worker_id = p_profile),
      'phases', (select coalesce(jsonb_agg(wa.phase order by wa.phase), '[]'::jsonb) from public.worker_areas wa where wa.worker_id = p_profile),
      'references', (select coalesce(jsonb_agg(jsonb_build_object('name', r.name, 'phone', r.phone, 'address', r.address)), '[]'::jsonb)
                       from public.worker_references r where r.worker_id = p_profile));
  else
    v_out := v_out || jsonb_build_object(
      'addresses', (select coalesce(jsonb_agg(jsonb_build_object('label', a.label, 'phase', a.phase, 'lane', a.lane, 'plot_no', a.plot_no, 'floor', a.floor)
                                              order by a.is_default desc, a.created_at), '[]'::jsonb)
                      from public.addresses a where a.resident_id = p_profile));
  end if;

  insert into public.audit_log (actor_id, action, table_name, record_id)
    select auth.uid(), 'verification_viewed', 'profiles', p_profile::text
     where not exists (select 1 from public.audit_log a
                        where a.table_name = 'profiles' and a.record_id = p_profile::text
                          and a.actor_id = auth.uid() and a.action = 'verification_viewed'
                          and a.created_at > now() - interval '10 minutes');
  return v_out;
end;
$function$;

drop function public.admin_verification_review_document(uuid, public.document_type, text, text);
CREATE OR REPLACE FUNCTION public.admin_verification_review_document(p_profile uuid, p_doc document_type, p_verdict text, p_note text, p_uploaded_at timestamptz DEFAULT NULL::timestamptz)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_uploaded timestamptz;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_profile = v_uid then
    raise exception 'you cannot decide on your own account';
  end if;
  select * into v_p from public.profiles where id = p_profile and role in ('worker', 'resident');
  if not found or v_p.verification_status = 'incomplete' then
    raise exception 'no such application';
  end if;
  if v_p.verification_status not in ('pending', 'visit_hq') then
    raise exception 'this application is not waiting for a decision';
  end if;
  if p_verdict is null or p_verdict not in ('verified', 'invalid', 'needs_resubmission') then
    raise exception 'choose verified, invalid or needs a new upload';
  end if;
  if v_note is not null and char_length(v_note) > 500 then
    raise exception 'the note is too long (500 characters at most)';
  end if;
  if p_verdict <> 'verified' and (v_note is null or char_length(v_note) < 3) then
    raise exception 'write what is wrong with this document';
  end if;
  select uploaded_at into v_uploaded from public.verification_documents where profile_id = p_profile and doc_type = p_doc;
  if not found then
    raise exception 'this document was not uploaded';
  end if;
  if p_uploaded_at is not null and p_uploaded_at <> v_uploaded then
    raise exception 'a new file was uploaded while this page was open: reload the page and check the new one';
  end if;

  insert into public.verification_document_reviews (profile_id, doc_type, verdict, note, doc_uploaded_at, reviewed_by)
  values (p_profile, p_doc, p_verdict, v_note, v_uploaded, v_uid);
  insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
  values (v_uid, 'verification_document_checked', 'profiles', p_profile::text,
          jsonb_build_object('document', p_doc, 'verdict', p_verdict), v_note);
end;
$function$;
revoke all on function public.admin_verification_review_document(uuid, public.document_type, text, text, timestamptz) from public, anon;
grant execute on function public.admin_verification_review_document(uuid, public.document_type, text, text, timestamptz) to authenticated;

-- and 3. The HQ visit ----------------------------------------------------------------------------------------------------
drop function public.admin_decide_verification(uuid, public.verification_decision, text, jsonb);
CREATE OR REPLACE FUNCTION public.admin_decide_verification(p_profile uuid, p_decision verification_decision, p_reason text, p_checklist jsonb, p_version text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_status public.verification_status;
  v_missing text[];
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_profile = v_uid then
    raise exception 'you cannot decide on your own account';
  end if;
  select * into v_p from public.profiles where id = p_profile and role in ('worker', 'resident') for update;
  if not found then
    raise exception 'no such application';
  end if;
  if v_p.verification_status not in ('pending', 'visit_hq') then
    raise exception 'this application is not waiting for a decision';
  end if;
  if v_p.account_status <> 'active' then
    raise exception 'this account is suspended';
  end if;
  if p_version is not null and p_version is distinct from private.verification_version(p_profile) then
    raise exception 'this application changed while the page was open: reload the page and check it again before you decide';
  end if;
  if p_checklist is null or jsonb_typeof(p_checklist) <> 'object' then
    raise exception 'the checklist is required';
  end if;
  if v_reason is not null and char_length(v_reason) > 500 then
    raise exception 'the reason is too long (500 characters at most)';
  end if;

  if p_decision = 'approve' then
    if not (select bool_and(value = 'true'::jsonb) from jsonb_each(p_checklist)) or p_checklist = '{}'::jsonb then
      raise exception 'tick every checklist item before approving';
    end if;
    v_missing := private.verification_missing(p_profile);
    if cardinality(v_missing) > 0 then
      raise exception 'cannot approve: missing %', array_to_string(v_missing, ', ');
    end if;
    if exists (select 1 from private.verification_doc_state(p_profile) s
                where s.verdict in ('invalid', 'needs_resubmission') and not s.stale) then
      raise exception 'cannot approve: a document is marked invalid or needs a new upload';
    end if;
    if v_p.verification_status = 'visit_hq' and exists (select 1 from public.verification_hq_visits h where h.profile_id = p_profile and h.status = 'scheduled') then
      raise exception 'cannot approve: record the HQ visit first';
    end if;
    v_status := 'approved';
  else
    if v_reason is null or char_length(v_reason) < 3 then
      raise exception 'write a reason the applicant will see';
    end if;
    v_status := (case p_decision when 'ask_for_changes' then 'needs_changes' when 'visit_hq' then 'visit_hq' else 'rejected' end)::public.verification_status;
  end if;

  -- the applicant is no longer expected at HQ: a visit that is still scheduled ends with this decision
  if v_status <> 'visit_hq' then
    update public.verification_hq_visits
       set status = 'cancelled', outcome_note = 'Closed by a decision on the application.', recorded_by = v_uid, recorded_at = now()
     where profile_id = p_profile and status = 'scheduled';
    if found then
      insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
      values (v_uid, 'hq_visit_cancelled', 'profiles', p_profile::text, jsonb_build_object('outcome', 'cancelled'), 'Closed by a decision on the application.');
    end if;
  end if;

  insert into public.verification_decisions (profile_id, decision, reason, checklist, decided_by)
  values (p_profile, p_decision, v_reason, p_checklist, v_uid);
  update public.profiles
     set verification_status = v_status, verification_reason = v_reason, verification_updated_at = now()
   where id = p_profile;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'verification_' || p_decision::text, 'profiles', p_profile::text,
          jsonb_build_object('status', v_p.verification_status), jsonb_build_object('status', v_status), v_reason);
  perform private.notify(p_profile, 'verification_decided', null,
    case when p_decision = 'approve' then jsonb_build_object('decision', p_decision)
         else jsonb_build_object('decision', p_decision, 'reason', v_reason) end);
end;
$function$;
revoke all on function public.admin_decide_verification(uuid, public.verification_decision, text, jsonb, text) from public, anon;
grant execute on function public.admin_decide_verification(uuid, public.verification_decision, text, jsonb, text) to authenticated;

-- visits that an earlier decision left open
update public.verification_hq_visits h
   set status = 'cancelled', outcome_note = 'Closed: the application was no longer in Visit HQ.', recorded_at = now()
  from public.profiles p
 where p.id = h.profile_id and h.status = 'scheduled' and p.verification_status <> 'visit_hq';

-- 4. Settings --------------------------------------------------------------------------------------------------------------
drop function public.admin_update_category(smallint, text, text, boolean);
CREATE OR REPLACE FUNCTION public.admin_update_category(p_id smallint, p_name text, p_subtitle text, p_active boolean, p_expected jsonb DEFAULT NULL::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_c public.categories;
  v_name text := btrim(coalesce(p_name, ''));
  v_sub text := nullif(btrim(coalesce(p_subtitle, '')), '');
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  -- one admin at a time: the second one waits here and then sees what the first one changed
  perform pg_advisory_xact_lock(hashtext('categories'));
  select * into v_c from public.categories where id = p_id for update;
  if not found then
    raise exception 'no such category';
  end if;
  if p_expected is not null and p_expected <> jsonb_build_object('name', v_c.name, 'subtitle', coalesce(v_c.subtitle, ''), 'active', v_c.active) then
    raise exception 'someone else changed this while the page was open: reload the page and check it before you save';
  end if;
  if char_length(v_name) not between 2 and 40 then
    raise exception 'the category name must be 2 to 40 characters';
  end if;
  if v_sub is not null and char_length(v_sub) > 80 then
    raise exception 'the description is too long (80 characters at most)';
  end if;
  if p_active is null then
    raise exception 'choose on or off';
  end if;
  if exists (select 1 from public.categories where id <> p_id and lower(name) = lower(v_name)) then
    raise exception 'a category with that name already exists';
  end if;
  if not p_active and v_c.active and (select count(*) from public.categories where active and id <> p_id) = 0 then
    raise exception 'at least one category must stay on';
  end if;
  update public.categories set name = v_name, subtitle = v_sub, active = p_active where id = p_id;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
  values (auth.uid(), 'category_updated', 'categories', p_id::text,
          jsonb_build_object('name', v_c.name, 'subtitle', v_c.subtitle, 'active', v_c.active),
          jsonb_build_object('name', v_name, 'subtitle', v_sub, 'active', p_active));
end;
$function$;
revoke all on function public.admin_update_category(smallint, text, text, boolean, jsonb) from public, anon;
grant execute on function public.admin_update_category(smallint, text, text, boolean, jsonb) to authenticated;

CREATE OR REPLACE FUNCTION public.admin_delete_category(p_id smallint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_c public.categories;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  -- one admin at a time: the second one waits here and then sees what the first one changed
  perform pg_advisory_xact_lock(hashtext('categories'));
  select * into v_c from public.categories where id = p_id for update;
  if not found then
    raise exception 'no such category';
  end if;
  if exists (select 1 from public.jobs where category_id = p_id) then
    raise exception 'jobs use this category, so it cannot be deleted; hide it instead';
  end if;
  if exists (select 1 from public.worker_categories where category_id = p_id) then
    raise exception 'workers use this category, so it cannot be deleted; hide it instead';
  end if;
  if v_c.active and (select count(*) from public.categories where active and id <> p_id) = 0 then
    raise exception 'at least one category must stay on';
  end if;
  delete from public.categories where id = p_id;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data)
  values (auth.uid(), 'category_deleted', 'categories', p_id::text,
          jsonb_build_object('name', v_c.name, 'subtitle', v_c.subtitle, 'active', v_c.active));
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_set_phase_active(p_phase smallint, p_active boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_old boolean;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_active is null then
    raise exception 'choose on or off';
  end if;
  perform pg_advisory_xact_lock(hashtext('service_areas'));
  select active into v_old from public.service_areas where phase = p_phase for update;
  if not found then
    raise exception 'no such phase';
  end if;
  if not p_active and v_old and (select count(*) from public.service_areas where active and phase <> p_phase) = 0 then
    raise exception 'at least one phase must stay on';
  end if;
  update public.service_areas set active = p_active where phase = p_phase;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
  values (auth.uid(), 'phase_updated', 'service_areas', p_phase::text, jsonb_build_object('active', v_old), jsonb_build_object('active', p_active));
end;
$function$;

drop function public.admin_dues_pay_to_save(text);
CREATE OR REPLACE FUNCTION public.admin_dues_pay_to_save(p_text text, p_expected text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_text text := btrim(coalesce(p_text, ''));
  v_old text;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if char_length(v_text) > 500 then
    raise exception 'keep it to 500 characters';
  end if;
  perform pg_advisory_xact_lock(hashtext('app_settings'));
  select s.value #>> '{}' into v_old from public.app_settings s where s.key = 'dues_pay_to';
  if p_expected is not null and p_expected <> coalesce(v_old, '') then
    raise exception 'someone else changed this while the page was open: reload the page and check it before you save';
  end if;
  insert into public.app_settings (key, value, updated_by) values ('dues_pay_to', to_jsonb(v_text), v_uid)
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
  values (v_uid, 'dues_pay_to_saved', 'app_settings', 'dues_pay_to',
          jsonb_build_object('value', coalesce(v_old, '')), jsonb_build_object('value', v_text));
end;
$function$;
revoke all on function public.admin_dues_pay_to_save(text, text) from public, anon;
grant execute on function public.admin_dues_pay_to_save(text, text) to authenticated;
