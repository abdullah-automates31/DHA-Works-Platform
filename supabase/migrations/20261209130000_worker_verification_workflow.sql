-- 0113: worker verification workflow (admin portal Workers page, owner request 9 Dec 2026).
--
-- What it adds, all for verified staff only (is_admin(), audited):
--   1. Document checks: staff mark each uploaded document Verified, Invalid or Needs a new upload, with a note.
--      Every check is kept (history). A check belongs to the file it was made on (doc_uploaded_at): when the applicant
--      uploads a new file, the old check no longer counts and the screen says "new upload since the check".
--   2. Internal notes: staff-only comments on an application. Never shown to the applicant.
--   3. HQ visits: for an application in "Visit HQ", staff schedule a visit (and can move it), then record the outcome
--      (came, did not come, cancelled) with a note. A walk-in can be recorded without scheduling first.
--   4. Duplicate check: the review screen lists other accounts with the same CNIC or the same phone number
--      (the same CNIC on a resident account is allowed by design, 0003, but staff should see it).
--   5. Stricter approval (admin_decide_verification): an application is approved only when
--        - the mandatory documents are there (worker: both CNIC sides, profile photo, police certificate or two
--          references, a trade and an area; resident: both CNIC sides and a utility bill), the same rules as
--          submit_for_review (0107);
--        - no current document check says Invalid or Needs a new upload;
--        - no HQ visit is still scheduled without an outcome.
--      Reject, Visit HQ and Ask for changes are unchanged.
--   6. admin_verification_detail returns the person code, registration date, availability, document upload times,
--      the checks, notes, HQ visits, submission times and duplicates; admin_verification_queue searches by person
--      code too and returns small flags (code, open document problems, duplicate, scheduled HQ visit).
--
-- New tables have row-level security on and no grants for app roles: only the security-definer functions below read
-- or write them.

-- 1. Tables --------------------------------------------------------------------------------------------------------
create table public.verification_document_reviews (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles (id) on delete cascade,
  doc_type public.document_type not null,
  verdict text not null check (verdict in ('verified', 'invalid', 'needs_resubmission')),
  note text check (note is null or char_length(note) between 1 and 500),
  doc_uploaded_at timestamptz not null,
  reviewed_by uuid not null references public.profiles (id),
  reviewed_at timestamptz not null default now()
);
create index verification_document_reviews_profile_idx on public.verification_document_reviews (profile_id, doc_type, reviewed_at desc);

create table public.verification_notes (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles (id) on delete cascade,
  body text not null check (char_length(body) between 3 and 1000),
  author_id uuid not null references public.profiles (id),
  created_at timestamptz not null default now()
);
create index verification_notes_profile_idx on public.verification_notes (profile_id, created_at desc);

create table public.verification_hq_visits (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles (id) on delete cascade,
  scheduled_for timestamptz,                       -- null for a walk-in recorded without scheduling
  status text not null default 'scheduled' check (status in ('scheduled', 'completed', 'missed', 'cancelled')),
  note text check (note is null or char_length(note) between 1 and 500),
  outcome_note text check (outcome_note is null or char_length(outcome_note) between 1 and 1000),
  created_by uuid not null references public.profiles (id),
  created_at timestamptz not null default now(),
  recorded_by uuid references public.profiles (id),
  recorded_at timestamptz
);
create index verification_hq_visits_profile_idx on public.verification_hq_visits (profile_id, created_at desc);
create unique index verification_hq_visits_one_open_idx on public.verification_hq_visits (profile_id) where status = 'scheduled';

alter table public.verification_document_reviews enable row level security;
alter table public.verification_notes enable row level security;
alter table public.verification_hq_visits enable row level security;
revoke all on public.verification_document_reviews, public.verification_notes, public.verification_hq_visits from public, anon, authenticated;

-- 2. Shared rules --------------------------------------------------------------------------------------------------
-- Which mandatory items are missing for this applicant (empty when complete). Mirrors submit_for_review (0107).
create function private.verification_missing(p_profile uuid)
returns text[]
language sql stable security definer set search_path = ''
as $$
  with p as (select role, cnic from public.profiles where id = p_profile),
       d as (select coalesce(array_agg(doc_type), '{}') as docs from public.verification_documents where profile_id = p_profile)
  select array_remove(array[
    case when not (d.docs @> array['cnic_front', 'cnic_back']::public.document_type[]) then 'CNIC (both sides)' end,
    case when p.role = 'resident' and not ('utility_bill' = any (d.docs)) then 'utility bill' end,
    case when p.role = 'worker' and not ('profile_photo' = any (d.docs)) then 'profile photo' end,
    case when p.role = 'worker' and not ('police_cert' = any (d.docs))
              and (select count(*) from public.worker_references r where r.worker_id = p_profile) < 2
         then 'police certificate or two references' end,
    case when p.role = 'worker' and not exists (select 1 from public.worker_categories c where c.worker_id = p_profile) then 'a trade' end,
    case when p.role = 'worker' and not exists (select 1 from public.worker_areas a where a.worker_id = p_profile) then 'an area' end
  ], null)
  from p, d;
$$;

-- The current check of each uploaded document: the newest check made on the file that is uploaded now.
create function private.verification_doc_state(p_profile uuid)
returns table (doc_type public.document_type, uploaded_at timestamptz, verdict text, note text, reviewed_at timestamptz,
               reviewed_by_name text, stale boolean)
language sql stable security definer set search_path = ''
as $$
  select d.doc_type, d.uploaded_at, r.verdict, r.note, r.reviewed_at,
         (select full_name from public.profiles s where s.id = r.reviewed_by),
         (r.id is not null and r.doc_uploaded_at <> d.uploaded_at)
    from public.verification_documents d
    left join lateral (
      select x.* from public.verification_document_reviews x
       where x.profile_id = d.profile_id and x.doc_type = d.doc_type
       order by x.reviewed_at desc limit 1) r on true
   where d.profile_id = p_profile;
$$;

revoke all on function private.verification_missing(uuid), private.verification_doc_state(uuid) from public, anon, authenticated;

-- 3. Document check ------------------------------------------------------------------------------------------------
create function public.admin_verification_review_document(p_profile uuid, p_doc public.document_type, p_verdict text, p_note text)
returns void
language plpgsql security definer set search_path = ''
as $$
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

  insert into public.verification_document_reviews (profile_id, doc_type, verdict, note, doc_uploaded_at, reviewed_by)
  values (p_profile, p_doc, p_verdict, v_note, v_uploaded, v_uid);
  insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
  values (v_uid, 'verification_document_checked', 'profiles', p_profile::text,
          jsonb_build_object('document', p_doc, 'verdict', p_verdict), v_note);
end;
$$;

-- 4. Internal notes ------------------------------------------------------------------------------------------------
create function public.admin_verification_add_note(p_profile uuid, p_body text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_body text := btrim(coalesce(p_body, ''));
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.profiles where id = p_profile and role in ('worker', 'resident') and verification_status <> 'incomplete') then
    raise exception 'no such application';
  end if;
  if char_length(v_body) < 3 then
    raise exception 'write a note';
  end if;
  if char_length(v_body) > 1000 then
    raise exception 'the note is too long (1000 characters at most)';
  end if;
  insert into public.verification_notes (profile_id, body, author_id) values (p_profile, v_body, v_uid);
  insert into public.audit_log (actor_id, action, table_name, record_id)
  values (v_uid, 'verification_note_added', 'profiles', p_profile::text);
end;
$$;

-- 5. HQ visits -----------------------------------------------------------------------------------------------------
-- Schedule a visit, or move the one already scheduled. Only for an application in "Visit HQ".
create function public.admin_hq_visit_schedule(p_profile uuid, p_when timestamptz, p_note text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_open public.verification_hq_visits;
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
  if not found or v_p.verification_status = 'incomplete' then
    raise exception 'no such application';
  end if;
  if v_p.verification_status <> 'visit_hq' then
    raise exception 'only an application asked to visit HQ can get a visit';
  end if;
  if p_when is null or p_when < now() - interval '1 hour' or p_when > now() + interval '60 days' then
    raise exception 'choose a visit time from now to 60 days ahead';
  end if;
  if v_note is not null and char_length(v_note) > 500 then
    raise exception 'the note is too long (500 characters at most)';
  end if;

  select * into v_open from public.verification_hq_visits where profile_id = p_profile and status = 'scheduled';
  if found then
    update public.verification_hq_visits set scheduled_for = p_when, note = coalesce(v_note, note) where id = v_open.id;
    insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
    values (v_uid, 'hq_visit_rescheduled', 'profiles', p_profile::text,
            jsonb_build_object('scheduled_for', v_open.scheduled_for), jsonb_build_object('scheduled_for', p_when), v_note);
  else
    insert into public.verification_hq_visits (profile_id, scheduled_for, note, created_by) values (p_profile, p_when, v_note, v_uid);
    insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
    values (v_uid, 'hq_visit_scheduled', 'profiles', p_profile::text, jsonb_build_object('scheduled_for', p_when), v_note);
  end if;
end;
$$;

-- Record what happened. 'completed' without a scheduled visit records a walk-in.
create function public.admin_hq_visit_record(p_profile uuid, p_outcome text, p_note text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_p public.profiles;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_open public.verification_hq_visits;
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
  if not found or v_p.verification_status = 'incomplete' then
    raise exception 'no such application';
  end if;
  if v_p.verification_status <> 'visit_hq' then
    raise exception 'only an application asked to visit HQ can get a visit';
  end if;
  if p_outcome is null or p_outcome not in ('completed', 'missed', 'cancelled') then
    raise exception 'choose came, did not come or cancelled';
  end if;
  if v_note is null or char_length(v_note) < 3 then
    raise exception 'write what happened at the visit';
  end if;
  if char_length(v_note) > 1000 then
    raise exception 'the note is too long (1000 characters at most)';
  end if;

  select * into v_open from public.verification_hq_visits where profile_id = p_profile and status = 'scheduled' for update;
  if found then
    update public.verification_hq_visits
       set status = p_outcome, outcome_note = v_note, recorded_by = v_uid, recorded_at = now()
     where id = v_open.id;
  elsif p_outcome = 'completed' then
    insert into public.verification_hq_visits (profile_id, scheduled_for, status, outcome_note, created_by, recorded_by, recorded_at)
    values (p_profile, null, 'completed', v_note, v_uid, v_uid, now());
  else
    raise exception 'there is no scheduled visit';
  end if;
  insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
  values (v_uid, 'hq_visit_' || p_outcome, 'profiles', p_profile::text, jsonb_build_object('outcome', p_outcome), v_note);
end;
$$;

-- 6. Decision: stricter approval ------------------------------------------------------------------------------------
create or replace function public.admin_decide_verification(
  p_profile uuid,
  p_decision public.verification_decision,
  p_reason text,
  p_checklist jsonb
)
returns void
language plpgsql security definer set search_path = ''
as $$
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
    if exists (select 1 from public.verification_hq_visits h where h.profile_id = p_profile and h.status = 'scheduled') then
      raise exception 'cannot approve: record the HQ visit first';
    end if;
    v_status := 'approved';
  else
    if v_reason is null or char_length(v_reason) < 3 then
      raise exception 'write a reason the applicant will see';
    end if;
    v_status := (case p_decision when 'ask_for_changes' then 'needs_changes' when 'visit_hq' then 'visit_hq' else 'rejected' end)::public.verification_status;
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
$$;

-- 7. Detail: everything for the review screen ----------------------------------------------------------------------
create or replace function public.admin_verification_detail(p_profile uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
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
$$;

-- 8. Queue: search by person code too, and small flags per row -------------------------------------------------------
create or replace function public.admin_verification_queue(
  p_role public.user_role,
  p_status public.verification_status,
  p_search text default null,
  p_filter smallint default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_like text := null;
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
      and (v_like is null or p.full_name ilike v_like or p.cnic ilike v_like or p.phone ilike v_like or p.code ilike v_like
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
$$;

-- 9. Grants --------------------------------------------------------------------------------------------------------
revoke all on function
  public.admin_verification_review_document(uuid, public.document_type, text, text),
  public.admin_verification_add_note(uuid, text),
  public.admin_hq_visit_schedule(uuid, timestamptz, text),
  public.admin_hq_visit_record(uuid, text, text)
from public, anon;
grant execute on function
  public.admin_verification_review_document(uuid, public.document_type, text, text),
  public.admin_verification_add_note(uuid, text),
  public.admin_hq_visit_schedule(uuid, timestamptz, text),
  public.admin_hq_visit_record(uuid, text, text)
to authenticated;
