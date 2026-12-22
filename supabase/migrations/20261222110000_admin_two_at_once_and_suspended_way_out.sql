-- Migration 0132 (review of 22 Dec 2026): two admins at once, and a suspended worker who could not be reactivated.
-- 1. admin_rules_save and admin_save_settings take the values the page showed (p_expected). If the saved values are different by
--    now, the save is refused, so an old open page can no longer put back an old DHA fee. Without p_expected they work as before.
-- 2. DHA's payment accounts are added and removed one at a time (admin_dues_pay_account_add / _remove). Before, every save replaced
--    the whole list with the copy that admin had loaded, so an account added meanwhile was lost.
-- 3. A suspended worker cannot be sent back to verification (reactivate first), and admin_user_detail also opens suspended people and
--    workers who were approved before. Before, Approve refused "suspended" while the page with Reactivate answered "no such user".

-- 1. Settings --------------------------------------------------------------------------------------------------------------------
drop function public.admin_rules_save(text, jsonb);
CREATE OR REPLACE FUNCTION public.admin_rules_save(p_group text, p_values jsonb, p_expected jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  r record;
  v_new numeric;
  v_cur numeric;
  v_old_json jsonb := '{}'::jsonb;
  v_new_json jsonb := '{}'::jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_group is null or not exists (select 1 from private.rule_registry() g where g.grp = p_group) then
    raise exception 'unknown settings section';
  end if;
  if jsonb_typeof(p_values) is distinct from 'object' then
    raise exception 'send the settings as one set of values';
  end if;
  if exists (select 1 from jsonb_object_keys(p_values) k
              where k not in (select key from private.rule_registry() where grp = p_group)) then
    raise exception 'unknown setting';
  end if;
  if (select count(*) from jsonb_object_keys(p_values)) <> (select count(*) from private.rule_registry() where grp = p_group) then
    raise exception 'send every setting of this section';
  end if;

  for r in select * from private.rule_registry() where grp = p_group order by ord loop
    if jsonb_typeof(p_values -> r.key) is distinct from 'number' then
      raise exception '% must be a number', r.label;
    end if;
    v_new := (p_values ->> r.key)::numeric;
    if v_new < r.lo or v_new > r.hi then
      raise exception '% must be between % and %', r.label, trim_scale(r.lo), trim_scale(r.hi);
    end if;
    if r.is_int and v_new <> trunc(v_new) then
      raise exception '% must be a whole number', r.label;
    end if;
    if not r.is_int and v_new <> round(v_new, 1) then
      raise exception '% can have one decimal at most', r.label;
    end if;
  end loop;
  if p_group = 'jobs' and (p_values ->> 'job_expiry_reminder_hours')::numeric >= (p_values ->> 'job_expiry_hours')::numeric then
    raise exception 'the reminder must come before the job expires';
  end if;

  -- one admin at a time: the second save waits here and then sees what the first one wrote
  perform pg_advisory_xact_lock(hashtext('app_settings'));
  if p_expected is not null then
    if jsonb_typeof(p_expected) <> 'object' then
      raise exception 'send the settings as one set of values';
    end if;
    if exists (select 1 from private.rule_registry() g left join public.app_settings s on s.key = g.key
                where g.grp = p_group
                  and p_expected -> g.key is distinct from to_jsonb(trim_scale(coalesce((s.value #>> '{}')::numeric, g.def)))) then
      raise exception 'someone else changed these settings while this page was open: reload the page and check the values before you save';
    end if;
  end if;

  for r in select * from private.rule_registry() where grp = p_group order by ord loop
    v_new := (p_values ->> r.key)::numeric;
    select coalesce((s.value #>> '{}')::numeric, r.def) into v_cur from public.app_settings s where s.key = r.key;
    v_cur := coalesce(v_cur, r.def);
    if v_cur <> v_new then
      insert into public.app_settings (key, value, updated_by)
      values (r.key, case when r.is_int then to_jsonb(v_new::integer) else to_jsonb(v_new) end, v_uid)
      on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by;
      v_old_json := v_old_json || jsonb_build_object(r.key, v_cur);
      v_new_json := v_new_json || jsonb_build_object(r.key, v_new);
    end if;
  end loop;

  if v_new_json <> '{}'::jsonb then
    insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
    values (v_uid, 'rules_saved', 'app_settings', p_group, v_old_json, v_new_json);
  end if;
  return jsonb_build_object('changed', (select count(*) from jsonb_object_keys(v_new_json)));
end;
$function$;
revoke all on function public.admin_rules_save(text, jsonb, jsonb) from public, anon;
grant execute on function public.admin_rules_save(text, jsonb, jsonb) to authenticated;

drop function public.admin_save_settings(text, boolean, boolean, integer, integer);
CREATE OR REPLACE FUNCTION public.admin_save_settings(p_helpline_number text, p_helpline_customer_enabled boolean, p_helpline_worker_enabled boolean, p_report_window_days integer, p_review_window_days integer, p_expected jsonb DEFAULT NULL::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_number text := btrim(coalesce(p_helpline_number, ''));
  v_old jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if v_number <> '' and v_number !~ '^[0-9+ -]{3,20}$' then
    raise exception 'the helpline number can only have digits, spaces, + and - (3 to 20 characters)';
  end if;
  if p_helpline_customer_enabled is null or p_helpline_worker_enabled is null then
    raise exception 'choose whether to show the helpline';
  end if;
  if (p_helpline_customer_enabled or p_helpline_worker_enabled) and v_number = '' then
    raise exception 'enter the helpline number before showing it in the apps';
  end if;
  if p_report_window_days is null or p_report_window_days not between 1 and 30 then
    raise exception 'the report window must be 1 to 30 days';
  end if;
  if p_review_window_days is null or p_review_window_days not between 1 and 30 then
    raise exception 'the review window must be 1 to 30 days';
  end if;

  -- one admin at a time: the second save waits here and then sees what the first one wrote
  perform pg_advisory_xact_lock(hashtext('app_settings'));
  v_old := public.admin_settings_get() - 'categories' - 'phases';
  if p_expected is not null and p_expected <> v_old then
    raise exception 'someone else changed these settings while this page was open: reload the page and check the values before you save';
  end if;
  update public.app_settings set value = to_jsonb(v_number), updated_by = v_uid where key = 'helpline_number';
  update public.app_settings set value = to_jsonb(p_helpline_customer_enabled), updated_by = v_uid where key = 'helpline_enabled';
  update public.app_settings set value = to_jsonb(p_helpline_worker_enabled), updated_by = v_uid where key = 'helpline_worker_enabled';
  update public.app_settings set value = to_jsonb(p_report_window_days), updated_by = v_uid where key = 'report_window_days';
  update public.app_settings set value = to_jsonb(p_review_window_days), updated_by = v_uid where key = 'review_window_days';
  insert into public.audit_log (actor_id, action, table_name, old_data, new_data)
  values (v_uid, 'settings_saved', 'app_settings', v_old,
          jsonb_build_object('helpline_number', v_number, 'helpline_enabled', p_helpline_customer_enabled,
                             'helpline_worker_enabled', p_helpline_worker_enabled,
                             'report_window_days', p_report_window_days, 'review_window_days', p_review_window_days));
end;
$function$;
revoke all on function public.admin_save_settings(text, boolean, boolean, integer, integer, jsonb) from public, anon;
grant execute on function public.admin_save_settings(text, boolean, boolean, integer, integer, jsonb) to authenticated;

-- 2. Payment accounts ------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_dues_pay_accounts()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'method', x.method, 'label', x.label, 'title', x.account_title, 'number', x.account_number) order by x.position)
                     from public.dues_pay_accounts x), '[]'::jsonb);
end;
$function$;

create function public.admin_dues_pay_account_add(p_method text, p_label text, p_title text, p_number text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_method text := lower(btrim(coalesce(p_method, '')));
  v_label text := nullif(btrim(coalesce(p_label, '')), '');
  v_title text := btrim(coalesce(p_title, ''));
  v_number text := btrim(coalesce(p_number, ''));
  v_old jsonb;
  v_id uuid;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  -- changing where workers send money is a sensitive change
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if v_method not in ('jazzcash', 'easypaisa', 'bank', 'sadapay', 'nayapay', 'raast', 'other') then
    raise exception 'choose how workers pay';
  end if;
  if char_length(v_title) < 1 or char_length(v_title) > 60 then
    raise exception 'enter the account title (up to 60 characters)';
  end if;
  if char_length(v_number) < 3 or char_length(v_number) > 40 then
    raise exception 'enter the number (3 to 40 characters)';
  end if;
  if v_label is not null and char_length(v_label) > 40 then
    raise exception 'the name is too long (40 characters)';
  end if;
  -- one admin at a time: the second save waits here and then sees what the first one wrote
  perform pg_advisory_xact_lock(hashtext('dues_pay_accounts'));
  if (select count(*) from public.dues_pay_accounts) >= 6 then
    raise exception 'at most 6 accounts: remove one first';
  end if;
  if exists (select 1 from public.dues_pay_accounts x where x.method = v_method and x.account_number = v_number) then
    raise exception 'this account is already in the list';
  end if;
  v_old := public.admin_dues_pay_accounts();
  insert into public.dues_pay_accounts (position, method, label, account_title, account_number)
  values ((select coalesce(max(x.position), 0) + 1 from public.dues_pay_accounts x), v_method, v_label, v_title, v_number)
  returning id into v_id;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
  values (v_uid, 'dues_pay_accounts_saved', 'dues_pay_accounts', v_id::text, jsonb_build_object('accounts', v_old),
          jsonb_build_object('accounts', public.admin_dues_pay_accounts()));
  return v_id;
end;
$$;
revoke all on function public.admin_dues_pay_account_add(text, text, text, text) from public, anon;
grant execute on function public.admin_dues_pay_account_add(text, text, text, text) to authenticated;

create function public.admin_dues_pay_account_remove(p_account uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_old jsonb;
  v_position smallint;
  v_next uuid;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  -- one admin at a time: the second save waits here and then sees what the first one wrote
  perform pg_advisory_xact_lock(hashtext('dues_pay_accounts'));
  v_old := public.admin_dues_pay_accounts();
  delete from public.dues_pay_accounts where id = p_account returning position into v_position;
  if not found then
    raise exception 'that account is already gone: reload the page';
  end if;
  -- close the gap, lowest first (a position is 1 to 6 and can be used once)
  for v_next in select x.id from public.dues_pay_accounts x where x.position > v_position order by x.position loop
    update public.dues_pay_accounts set position = position - 1 where id = v_next;
  end loop;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
  values (v_uid, 'dues_pay_accounts_saved', 'dues_pay_accounts', p_account::text, jsonb_build_object('accounts', v_old),
          jsonb_build_object('accounts', public.admin_dues_pay_accounts()));
end;
$$;
revoke all on function public.admin_dues_pay_account_remove(uuid) from public, anon;
grant execute on function public.admin_dues_pay_account_remove(uuid) to authenticated;

-- The old whole-list save stays only until every open portal page uses the two functions above; it waits for the same lock.
CREATE OR REPLACE FUNCTION public.admin_dues_pay_accounts_save(p_accounts jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_old jsonb;
  v_new jsonb;
  v_item jsonb;
  v_i integer := 0;
  v_method text;
  v_label text;
  v_title text;
  v_number text;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  -- changing where workers send money is a sensitive change
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if p_accounts is null or jsonb_typeof(p_accounts) <> 'array' then
    raise exception 'send the accounts as a list';
  end if;
  if jsonb_array_length(p_accounts) > 6 then
    raise exception 'at most 6 accounts';
  end if;

  -- one admin at a time: the second save waits here and then sees what the first one wrote
  perform pg_advisory_xact_lock(hashtext('dues_pay_accounts'));
  v_old := public.admin_dues_pay_accounts();
  -- the API role refuses a DELETE without a WHERE clause (safeupdate), so the whole list is matched explicitly
  delete from public.dues_pay_accounts where id is not null;
  for v_item in select * from jsonb_array_elements(p_accounts) loop
    v_i := v_i + 1;
    v_method := lower(btrim(coalesce(v_item ->> 'method', '')));
    v_label := nullif(btrim(coalesce(v_item ->> 'label', '')), '');
    v_title := btrim(coalesce(v_item ->> 'title', ''));
    v_number := btrim(coalesce(v_item ->> 'number', ''));
    if v_method not in ('jazzcash', 'easypaisa', 'bank', 'sadapay', 'nayapay', 'raast', 'other') then
      raise exception 'account %: choose how workers pay', v_i;
    end if;
    if char_length(v_title) < 1 or char_length(v_title) > 60 then
      raise exception 'account %: enter the account title (up to 60 characters)', v_i;
    end if;
    if char_length(v_number) < 3 or char_length(v_number) > 40 then
      raise exception 'account %: enter the number (3 to 40 characters)', v_i;
    end if;
    if v_label is not null and char_length(v_label) > 40 then
      raise exception 'account %: the name is too long (40 characters)', v_i;
    end if;
    insert into public.dues_pay_accounts (position, method, label, account_title, account_number)
    values (v_i, v_method, v_label, v_title, v_number);
  end loop;
  v_new := public.admin_dues_pay_accounts();
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data)
  values (v_uid, 'dues_pay_accounts_saved', 'dues_pay_accounts', 'all', jsonb_build_object('accounts', v_old), jsonb_build_object('accounts', v_new));
end;
$function$;

-- 3. Suspended workers -----------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_reopen_approved(p_profile uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_live integer;
  v_quotes integer;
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
  select * into v_p from public.profiles where id = p_profile and role = 'worker' for update;
  if not found then
    raise exception 'no such application';
  end if;
  if v_p.verification_status <> 'approved' then
    raise exception 'only an approved worker can be sent back to verification';
  end if;
  -- Approve refuses a suspended account, so sending one back would leave it with no way out
  if v_p.account_status <> 'active' then
    raise exception 'this account is suspended or closed: reactivate it first';
  end if;
  if v_reason is null or char_length(v_reason) < 3 then
    raise exception 'write a reason the worker will see';
  end if;
  if char_length(v_reason) > 500 then
    raise exception 'the reason is too long (500 characters at most)';
  end if;

  select count(*) into v_live
    from public.jobs j
   where j.status in ('scheduled', 'in_progress')
     and exists (select 1 from public.quotes q where q.job_id = j.id and q.worker_id = p_profile and q.status = 'accepted');
  if v_live > 0 then
    raise exception 'this worker has % live job(s); finish, replace or cancel them first', v_live;
  end if;
  select count(*) into v_quotes
    from public.quotes q join public.jobs j on j.id = q.job_id
   where q.worker_id = p_profile and q.status = 'sent' and j.status in ('open', 'interested', 'quoted');
  if v_quotes > 0 then
    raise exception 'this worker has % quote(s) waiting for a customer; wait for them or replace the worker first', v_quotes;
  end if;

  insert into public.verification_decisions (profile_id, decision, reason, checklist, decided_by)
  values (p_profile, 'visit_hq', v_reason, '{}'::jsonb, v_uid);
  update public.profiles
     set verification_status = 'visit_hq', verification_reason = v_reason, verification_updated_at = now()
   where id = p_profile;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'verification_reopened_approved', 'profiles', p_profile::text,
          jsonb_build_object('status', 'approved'), jsonb_build_object('status', 'visit_hq'), v_reason);
  perform private.notify(p_profile, 'verification_decided', null, jsonb_build_object('decision', 'visit_hq', 'reason', v_reason));
end;
$function$;

CREATE OR REPLACE FUNCTION public.admin_user_detail(p_profile uuid)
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
  select * into v_p from public.profiles where id = p_profile and role in ('worker', 'resident')
     -- approved now, or suspended (staff must be able to reactivate), or approved before and sent back to verification
     and (verification_status = 'approved' or account_status = 'suspended'
          or exists (select 1 from public.verification_decisions v where v.profile_id = p_profile and v.decision = 'approve')
          or exists (select 1 from public.audit_log a where a.table_name = 'profiles' and a.record_id = p_profile::text
                                                       and a.action = 'verification_reopened_approved'));
  if not found then
    raise exception 'no such user';
  end if;

  v_out := jsonb_build_object(
    'id', v_p.id, 'role', v_p.role, 'full_name', v_p.full_name, 'phone', v_p.phone, 'email', v_p.email,
    'cnic_masked', case when v_p.cnic is null then null else left(v_p.cnic, 5) || '-*******-' || right(v_p.cnic, 1) end,
    'verification_status', v_p.verification_status, 'created_at', v_p.created_at, 'avatar_path', v_p.avatar_path,
    'account_status', v_p.account_status, 'suspended_at', v_p.suspended_at, 'suspension_reason', v_p.suspension_reason, 'suspended_until', v_p.suspended_until,
    'verified_at', (select max(decided_at) from public.verification_decisions where profile_id = p_profile and decision = 'approve'),
    'open_reports', (select count(*) from public.reports where against_id = p_profile and status <> 'resolved'),
    'past_suspensions', (select count(*) from public.audit_log where action = 'account_suspended' and record_id = p_profile::text),
    'documents', (select coalesce(jsonb_agg(jsonb_build_object('type', d.doc_type, 'path', d.storage_path) order by d.doc_type), '[]'::jsonb)
                    from public.verification_documents d where d.profile_id = p_profile),
    'notes', (select coalesce(jsonb_agg(jsonb_build_object('id', n.id, 'note', n.note, 'created_at', n.created_at,
                                                          'author_name', (select full_name from public.profiles where id = n.author_id))
                                        order by n.created_at desc), '[]'::jsonb)
                from public.staff_notes n where n.profile_id = p_profile));

  if v_p.role = 'worker' then
    v_out := v_out || jsonb_build_object(
      'worker', (select jsonb_build_object('experience_years', w.experience_years, 'about', w.about, 'rating_avg', w.rating_avg,
                                           'rating_count', w.rating_count, 'jobs_done', w.jobs_done)
                   from public.worker_details w where w.profile_id = p_profile),
      'categories', (select coalesce(jsonb_agg(c.name order by c.sort), '[]'::jsonb)
                       from public.worker_categories wc join public.categories c on c.id = wc.category_id where wc.worker_id = p_profile),
      'phases', (select coalesce(jsonb_agg(wa.phase order by wa.phase), '[]'::jsonb) from public.worker_areas wa where wa.worker_id = p_profile),
      'recent_jobs', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'code', x.code, 'title', x.title, 'status', x.status,
                                                                   'other_name', x.other_name, 'quote_total', x.quote_total)
                                                order by x.updated_at desc), '[]'::jsonb)
                        from (select j.id, j.code, j.title, j.status, j.updated_at, rp.full_name as other_name,
                                     (select q.total from public.quotes q where q.id = j.accepted_quote_id) as quote_total
                                from public.jobs j join public.profiles rp on rp.id = j.resident_id
                               where j.accepted_worker_id = p_profile
                               order by j.updated_at desc limit 5) x));
  else
    v_out := v_out || jsonb_build_object(
      'addresses', (select coalesce(jsonb_agg(jsonb_build_object('label', a.label, 'phase', a.phase, 'lane', a.lane, 'plot_no', a.plot_no, 'floor', a.floor)
                                              order by a.is_default desc, a.created_at), '[]'::jsonb)
                      from public.addresses a where a.resident_id = p_profile),
      'jobs_count', (select count(*) from public.jobs where resident_id = p_profile and status <> 'draft'),
      'recent_jobs', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'code', x.code, 'title', x.title, 'status', x.status,
                                                                   'other_name', x.other_name, 'quote_total', x.quote_total)
                                                order by x.updated_at desc), '[]'::jsonb)
                        from (select j.id, j.code, j.title, j.status, j.updated_at, wp.full_name as other_name,
                                     (select q.total from public.quotes q where q.id = j.accepted_quote_id) as quote_total
                                from public.jobs j left join public.profiles wp on wp.id = j.accepted_worker_id
                               where j.resident_id = p_profile and j.status <> 'draft'
                               order by j.updated_at desc limit 5) x));
  end if;

  insert into public.audit_log (actor_id, action, table_name, record_id)
    select auth.uid(), 'user_viewed', 'profiles', p_profile::text
     where not exists (select 1 from public.audit_log a
                        where a.table_name = 'profiles' and a.record_id = p_profile::text
                          and a.actor_id = auth.uid() and a.action = 'user_viewed'
                          and a.created_at > now() - interval '10 minutes');
  return v_out;
end;
$function$;
