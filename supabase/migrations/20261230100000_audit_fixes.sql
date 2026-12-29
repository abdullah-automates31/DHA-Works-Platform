-- Four fixes from the 29 Dec 2026 audit:
--   post_job: no job for a day that is over, and a daily limit (setting post_job_daily_limit, 20 when there is no row; 0 = no limit).
--   submit_review: the rating days count from the later of completion and the cash record.
--   admin_dues_record_payment: the same office cash without a receipt number is not recorded twice on one day.
--   admin_verification_review_document: a page that shows an old result cannot overwrite a newer one (p_seen).

create or replace function public.post_job(p_job_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := private.me('resident');
  v_job public.jobs;
  v_photos integer;
  v_limit integer := private.setting_int('post_job_daily_limit', 20);
begin
  select * into v_job from public.jobs where id = p_job_id and resident_id = v_uid for update;
  if not found or v_job.status <> 'draft' then
    raise exception 'draft not found';
  end if;
  select count(*) into v_photos from public.job_photos where job_id = p_job_id;
  if v_photos < 1 then
    raise exception 'add at least one photo';
  end if;
  if char_length(trim(v_job.description)) < 10 then
    raise exception 'describe the problem (at least 10 characters)';
  end if;
  if v_job.urgency = 'scheduled' and v_job.preferred_date is null then
    raise exception 'choose a preferred date';
  end if;
  if v_job.urgency = 'scheduled' and v_job.preferred_date < (now() at time zone 'Asia/Karachi')::date then
    raise exception 'choose today or a later day';
  end if;
  -- One person's posts are counted one at a time, so two taps together cannot both slip under the limit.
  perform pg_advisory_xact_lock(hashtextextended('post:' || v_uid::text, 0));
  if v_limit > 0 and (select count(*) from public.jobs j where j.resident_id = v_uid and j.posted_at > now() - interval '24 hours') >= v_limit then
    raise exception 'you have posted % jobs in the last 24 hours: please try again tomorrow', v_limit;
  end if;

  update public.jobs set status = 'open', posted_at = now() where id = p_job_id;
  perform private.record(p_job_id, 'posted', v_uid);

  insert into public.notifications (user_id, type, job_id, payload)
  select p.id, 'new_job', p_job_id, jsonb_build_object('title', v_job.title, 'phase', v_job.phase)
  from public.profiles p
  where p.role = 'worker' and p.verification_status = 'approved' and p.account_status = 'active'
    and exists (select 1 from public.worker_categories wc where wc.worker_id = p.id and wc.category_id = v_job.category_id)
    and exists (select 1 from public.worker_areas wa where wa.worker_id = p.id and wa.phase = v_job.phase);
end;
$$;

create or replace function public.submit_review(p_job_id uuid, p_behaviour smallint, p_completeness smallint, p_quality smallint, p_hire_again boolean, p_comment text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('resident', false);
  v_job public.jobs;
  v_window integer := private.setting_int('review_window_days', 7);
  v_score numeric := (p_behaviour + p_completeness + p_quality) / 3.0;
begin
  select * into v_job from public.jobs where id = p_job_id and resident_id = v_uid for update;
  if not found or v_job.status <> 'cash_collected' then
    raise exception 'you can rate the worker once payment is confirmed';
  end if;
  -- The days are counted from the later of the two: a customer cannot rate before the cash is recorded.
  if now() > greatest(v_job.completed_at, (select c.worker_recorded_at from public.cash_records c where c.job_id = p_job_id))
             + make_interval(days => v_window) then
    raise exception 'the rating period for this job has ended';
  end if;
  insert into public.reviews (job_id, resident_id, worker_id, behaviour, completeness, quality, hire_again, comment)
  values (p_job_id, v_uid, v_job.accepted_worker_id, p_behaviour, p_completeness, p_quality, p_hire_again,
          nullif(trim(p_comment), ''));
  -- The worker's average is worked out by the trigger on reviews, which leaves hidden reviews out.
  update public.jobs set status = 'reviewed' where id = p_job_id;
  perform private.record(p_job_id, 'reviewed', v_uid);

  if v_score < 3 then
    insert into public.reports (job_id, reporter_id, against_id, reporter_role, kind, reason_text, system_generated)
    values (p_job_id, v_uid, v_job.accepted_worker_id, 'resident', 'poor_work',
            format('Rated %s out of 5 (behaviour %s, completeness %s, quality %s)%s',
                   round(v_score, 1), p_behaviour, p_completeness, p_quality,
                   case when nullif(trim(p_comment), '') is null then '' else ': ' || trim(p_comment) end),
            true);
    perform private.notify_admins('poor_work_report', p_job_id);
  end if;
end;
$function$;

create or replace function public.admin_dues_record_payment(p_worker uuid, p_amount integer, p_method text, p_reference text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_ref text := nullif(btrim(coalesce(p_reference, '')), '');
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_id uuid;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.profiles p where p.id = p_worker and p.role = 'worker') then
    raise exception 'worker not found';
  end if;
  if p_method is null or p_method not in ('jazzcash', 'easypaisa', 'bank', 'sadapay', 'nayapay', 'other', 'office_cash') then
    raise exception 'choose how the payment was made';
  end if;
  if p_amount is null or p_amount < 1 or p_amount > 10000000 then
    raise exception 'enter the amount received';
  end if;
  if p_method <> 'office_cash' and (v_ref is null or char_length(v_ref) < 3 or char_length(v_ref) > 60) then
    raise exception 'enter the transaction ID (3 to 60 characters)';
  end if;
  if v_ref is not null and char_length(v_ref) > 60 then
    raise exception 'the reference is too long';
  end if;
  if v_note is not null and char_length(v_note) > 300 then
    raise exception 'the note is too long';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('dues:' || p_worker::text, 0));
  -- Without a receipt number nothing else tells a second click from a second payment.
  if p_method = 'office_cash' and v_ref is null and exists (
    select 1 from public.dues_payments d
     where d.worker_id = p_worker and d.method = 'office_cash' and d.reference is null and d.amount = p_amount and d.status = 'confirmed'
       and (d.created_at at time zone 'Asia/Karachi')::date = (now() at time zone 'Asia/Karachi')::date
  ) then
    raise exception 'the same cash amount was already recorded today: enter a receipt number to record it again';
  end if;
  begin
    insert into public.dues_payments (worker_id, amount, method, reference, note, status, created_by, decided_by, decided_at)
    values (p_worker, p_amount, p_method, v_ref, v_note, 'confirmed', v_uid, v_uid, now())
    returning id into v_id;
  exception when unique_violation then
    raise exception 'this transaction ID was already used';
  end;
  insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
  values (v_uid, 'dues_payment_recorded', 'dues_payments', v_id::text,
          jsonb_build_object('worker_id', p_worker, 'amount', p_amount, 'method', p_method, 'reference', v_ref), v_note);
  perform private.notify(p_worker, 'dues_payment_decided', null,
    jsonb_build_object('status', 'confirmed', 'amount', p_amount, 'reason', null));
  return v_id;
end;
$function$;

drop function public.admin_verification_review_document(uuid, public.document_type, text, text, timestamptz);
create or replace function public.admin_verification_review_document(p_profile uuid, p_doc document_type, p_verdict text, p_note text, p_uploaded_at timestamptz DEFAULT NULL::timestamptz, p_seen text DEFAULT NULL::text)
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
  v_now text;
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
  select uploaded_at into v_uploaded from public.verification_documents where profile_id = p_profile and doc_type = p_doc for update;
  if not found then
    raise exception 'this document was not uploaded';
  end if;
  if p_uploaded_at is not null and p_uploaded_at <> v_uploaded then
    raise exception 'a new file was uploaded while this page was open: reload the page and check the new one';
  end if;

  -- p_seen is the result the page showed ('none' when it showed none); an older page sends nothing.
  if p_seen is not null then
    select s.verdict into v_now from private.verification_doc_state(p_profile) s where s.doc_type = p_doc and not s.stale;
    if coalesce(v_now, 'none') <> p_seen then
      raise exception 'someone else checked this document while this page was open: reload the page';
    end if;
  end if;

  insert into public.verification_document_reviews (profile_id, doc_type, verdict, note, doc_uploaded_at, reviewed_by)
  values (p_profile, p_doc, p_verdict, v_note, v_uploaded, v_uid);
  insert into public.audit_log (actor_id, action, table_name, record_id, new_data, reason)
  values (v_uid, 'verification_document_checked', 'profiles', p_profile::text,
          jsonb_build_object('document', p_doc, 'verdict', p_verdict), v_note);
end;
$function$;
revoke all on function public.admin_verification_review_document(uuid, public.document_type, text, text, timestamptz, text) from public, anon;
grant execute on function public.admin_verification_review_document(uuid, public.document_type, text, text, timestamptz, text) to authenticated;
