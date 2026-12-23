-- Migration 0145 (23 Dec 2026): who may read what in the worker app, and faster file checks.
--
-- 1. Opening one job photo made the database test every photo row. The check now finds the photo by its path first (two new indexes, one function).
-- 2. The other person on a job no longer sees that a report was filed, the staff flag that comes with it, or why somebody asked to cancel.
--    job_events now lists the events the other side may see; a new event type stays hidden until it is added to that list.
-- 3. A worker sees the customer's phone, plot and floor from the acceptance until 7 days after the job is completed (setting worker_contact_days),
--    and not while the worker is suspended (owner decision, 23 Dec 2026).
-- 4. The upload limits counted a person's files by reading the whole file list. They now read only that person's part of the index.

-- 1. Job photos, voice notes and bills --------------------------------------------------------------------------------------------------
create index if not exists job_photos_storage_path_idx on public.job_photos (storage_path);
create index if not exists jobs_voice_note_path_idx on public.jobs (voice_note_path) where voice_note_path is not null;

create or replace function public.can_read_job_media(p_name text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.job_photos ph where ph.storage_path = p_name and public.can_view_job(ph.job_id))
      or exists (select 1 from public.jobs j where j.voice_note_path = p_name and public.can_view_job(j.id))
      or exists (select 1 from public.jobs j where j.material_bill_path = p_name and j.resident_id = (select auth.uid()))
      or exists (select 1 from public.quotes q join public.jobs j on j.id = q.job_id
                  where q.material_bill_path = p_name and not q.busy_eta_pending and j.resident_id = (select auth.uid()));
$$;
revoke all on function public.can_read_job_media(text) from public, anon;
grant execute on function public.can_read_job_media(text) to authenticated;

drop policy if exists job_media_read on storage.objects;
create policy job_media_read on storage.objects for select to authenticated
  using (bucket_id = 'job-media'
         and ((storage.foldername(name))[1] = (select auth.uid())::text
              or (select public.is_admin())
              or public.can_read_job_media(name)));

-- 2. Reports, staff flags and cancellation reasons --------------------------------------------------------------------------------------
drop policy if exists job_events_read on public.job_events;
create policy job_events_read on public.job_events for select to authenticated
  using (public.is_admin()
         or ((public.is_job_owner(job_id) or (public.is_accepted_worker(job_id) and not resident_only))
             and (actor_id = (select auth.uid())
                  or event_type = any (array[
                    'posted', 'edited', 'interest', 'interest_withdrawn', 'quote_sent', 'quote_revised', 'quote_accepted', 'quote_rejected',
                    'quote_withdrawn', 'time_change_requested', 'time_change_accepted', 'time_change_countered', 'time_change_declined',
                    'scheduled', 'started', 'bill_attached', 'completed', 'cash_worker', 'cash_collected', 'reviewed', 'stuck',
                    'cancelled', 'cancelled_by_staff', 'cancellation_withdrawn', 'cancellation_declined', 'expired', 'closed_no_visit',
                    'expiry_reminder', 'rating_reminder', 'worker_replaced', 'worker_replaced_by_staff']))));

-- Column rights: a new column of these tables is readable only after its own grant (the same rule as on quotes since 0087).
revoke select on public.jobs from authenticated;
grant select (id, code, resident_id, category_id, address_id, phase, lane, title, description, urgency, preferred_date, window_from, window_to,
              voice_note_path, status, posted_at, accepted_quote_id, accepted_worker_id, scheduled_start, scheduled_end, started_at, completed_at,
              stuck_since, stuck_reason, created_at, updated_at, material_bill_path, worker_reminded_at, worker_overdue_notified_at, open_since)
  on public.jobs to authenticated;
revoke select on public.cancellation_requests from authenticated;
grant select (id, job_id, requester_id, requester_role, status, decided_at, created_at) on public.cancellation_requests to authenticated;
revoke select (reject_reason) on public.quotes from authenticated;

-- 3. The customer's phone, plot and floor -----------------------------------------------------------------------------------------------
-- The one place with the rule: the view below and the policy on job_private both ask this function.
create or replace function public.worker_sees_contact(p_job uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.jobs j join public.profiles p on p.id = j.accepted_worker_id
     where j.id = p_job and j.accepted_worker_id = (select auth.uid()) and p.account_status = 'active'
       and j.status not in ('cancelled', 'expired')
       and (j.completed_at is null
            or j.completed_at > now() - make_interval(days => greatest(private.setting_int('worker_contact_days', 7), 0))));
$$;
revoke all on function public.worker_sees_contact(uuid) from public, anon;
grant execute on function public.worker_sees_contact(uuid) to authenticated;

drop policy if exists job_private_read on public.job_private;
create policy job_private_read on public.job_private for select to authenticated
  using (public.is_job_owner(job_id) or public.is_admin() or public.worker_sees_contact(job_id));

create or replace view public.worker_jobs with (security_invoker = false) as
select j.id, j.code,
  case when rj.hidden then 'open'::public.job_status else j.status end as status,
  j.title,
  case when rj.hidden or j.status = 'cancelled' then null else j.description end as description,
  j.category_id, c.name as category_name,
  j.phase,
  case when rj.hidden or j.status = 'cancelled' then null else j.lane end as lane,
  j.urgency,
  case when rj.hidden or j.status = 'cancelled' then null else j.voice_note_path end as voice_note_path,
  j.posted_at,
  case when rj.hidden then null else j.scheduled_start end as scheduled_start,
  case when rj.hidden then null else j.scheduled_end end as scheduled_end,
  case when rj.hidden then null else j.started_at end as started_at,
  case when rj.hidden then null else j.completed_at end as completed_at,
  case when rj.hidden then null else j.stuck_since end as stuck_since,
  -- 0145: a report by the customer is not shown to the worker
  case when rj.hidden or j.under_review_reason like 'report\_%' then null else j.under_review_reason end as under_review_reason,
  (j.accepted_worker_id = (select auth.uid())) as is_mine,
  mq.id as my_quote_id, mq.status as my_quote_status, mq.total as my_quote_total,
  case when j.accepted_worker_id = (select auth.uid()) and j.status <> 'cancelled' then rp.full_name end as resident_name,
  -- 0145: empty unless worker_sees_contact says yes (see the join)
  jp.resident_phone,
  jp.plot_no,
  jp.floor,
  (not rj.hidden and exists (select 1 from public.cancellation_requests r where r.job_id = j.id and r.status = 'pending')) as cancellation_pending,
  case when rj.hidden then null else j.preferred_date end as preferred_date,
  case when rj.hidden then null else j.window_from end as window_from,
  case when rj.hidden then null else j.window_to end as window_to,
  (j.accepted_worker_id = (select auth.uid())
    and exists (select 1 from public.cash_records cr where cr.job_id = j.id and cr.worker_amount is not null)) as cash_recorded,
  mq.revision as my_quote_revision,
  -- 0099: why and when the job closed
  case when rj.hidden then null
       when j.status = 'cancelled' then 'cancelled'
       when j.status = 'expired' then case when ce.event_type = 'closed_no_visit' then 'closed_no_visit' else 'expired' end
  end as closure_kind,
  case when rj.hidden or j.status not in ('cancelled', 'expired') then null else coalesce(ce.created_at, j.updated_at) end as closed_at,
  case when j.status = 'cancelled' and not rj.hidden and j.accepted_worker_id = (select auth.uid()) then j.cancel_reason end as closure_reason,
  coalesce(ce.event_type = 'cancelled_by_staff', false) as closed_by_staff,
  case when ce.event_type = 'closed_no_visit' then nullif(ce.payload ->> 'days', '')::integer
       when j.status = 'expired' and not rj.hidden
         then round(extract(epoch from (coalesce(ce.created_at, j.updated_at) - coalesce(j.open_since, j.posted_at))) / 3600)::integer
  end as closure_detail
from public.jobs j
join public.categories c on c.id = j.category_id
left join lateral (
  select q.id, q.status, q.total, q.revision from public.quotes q
  where q.job_id = j.id and q.worker_id = (select auth.uid()) order by q.created_at desc limit 1
) mq on true
cross join lateral (select public.worker_is_rejected_on(j.id) as hidden) rj
left join public.job_private jp on jp.job_id = j.id and j.accepted_worker_id = (select auth.uid()) and public.worker_sees_contact(j.id)
left join public.profiles rp on rp.id = j.resident_id and j.accepted_worker_id = (select auth.uid())
left join lateral (
  select e.event_type, e.created_at, e.payload
    from public.job_events e
   where e.job_id = j.id and j.status in ('cancelled', 'expired') and not rj.hidden
     and e.event_type in ('cancelled_by_staff', 'cancelled', 'expired', 'closed_no_visit')
   order by e.created_at desc, e.id desc
   limit 1
) ce on true
where (j.status <> 'cancelled' or rj.hidden or j.accepted_worker_id = (select auth.uid()))
  and j.id in (
    select x.id from public.jobs x where x.accepted_worker_id = (select auth.uid())
    union
    select q2.job_id from public.quotes q2 where q2.worker_id = (select auth.uid())
    union
    select i2.job_id from public.job_interests i2 where i2.worker_id = (select auth.uid())
  )
  and (j.accepted_worker_id = (select auth.uid())
       or mq.id is not null
       or exists (select 1 from public.job_interests i where i.job_id = j.id and i.worker_id = (select auth.uid())));

-- The customer's list: the same rule for a report filed by the worker. Only that one column changes.
create or replace view public.resident_jobs with (security_invoker = false) as
 SELECT j.id,
    j.code,
    j.status,
    j.title,
    j.description,
    j.category_id,
    c.name AS category_name,
    j.address_id,
    j.phase,
    j.lane,
    j.urgency,
    j.preferred_date,
    j.window_from,
    j.window_to,
    j.voice_note_path,
    j.posted_at,
    j.posted_at + make_interval(hours => private.setting_int('job_expiry_hours'::text, 24)) AS expires_at,
    j.accepted_quote_id,
    j.accepted_worker_id,
    j.scheduled_start,
    j.scheduled_end,
    j.started_at,
    j.completed_at,
    j.stuck_since,
    case when j.under_review_reason like 'report\_%' then null else j.under_review_reason end as under_review_reason,
    j.created_at,
    j.updated_at,
    ( SELECT count(*) AS count
           FROM job_interests i
          WHERE i.job_id = j.id AND i.withdrawn_at IS NULL) AS interest_count,
    ( SELECT count(*) AS count
           FROM quotes q
          WHERE q.job_id = j.id AND q.status = 'sent'::quote_status) AS quote_count,
    ( SELECT min(q.total) AS min
           FROM quotes q
          WHERE q.job_id = j.id AND q.status = 'sent'::quote_status) AS lowest_quote,
    ( SELECT count(*) AS count
           FROM job_views v
          WHERE v.job_id = j.id) AS viewed_count,
    ( SELECT p.storage_path
           FROM job_photos p
          WHERE p.job_id = j.id
          ORDER BY p.sort
         LIMIT 1) AS thumb_path,
    (EXISTS ( SELECT 1
           FROM cancellation_requests r
          WHERE r.job_id = j.id AND r.status = 'pending'::cancellation_status)) AS cancellation_pending,
    j.material_bill_path
   FROM jobs j
     JOIN categories c ON c.id = j.category_id
  WHERE j.resident_id = (( SELECT auth.uid() AS uid));

-- 4. Upload limits: the same numbers, read from the index -------------------------------------------------------------------------------
-- A person's files start with "<their id>/"; "0" is the character after "/", so the range below is exactly that folder.
create or replace function public.can_upload_media(p_bucket text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
           select 1 from public.profiles p
           where p.id = (select auth.uid()) and p.account_status = 'active'
             and p.role = any (case p_bucket
                                 when 'job-media' then array['resident', 'worker']::public.user_role[]
                                 when 'worker-media' then array['worker']::public.user_role[]
                                 when 'report-media' then array['resident', 'worker']::public.user_role[]
                                 when 'identity' then array['resident', 'worker']::public.user_role[]
                                 else array[]::public.user_role[]
                               end))
     and (select count(*) from storage.objects o
          where o.bucket_id = p_bucket and o.name collate "C" >= (select auth.uid())::text || '/' and o.name collate "C" < (select auth.uid())::text || '0'
            and o.created_at > now() - interval '30 days')
         < case p_bucket when 'job-media' then 600 when 'worker-media' then 100 when 'report-media' then 100 when 'identity' then 30 else 0 end;
$function$;

create or replace function public.can_upload_dues_proof()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'worker')
     and (select count(*) from storage.objects o
           where o.bucket_id = 'dues-proof' and o.name collate "C" >= (select auth.uid())::text || '/' and o.name collate "C" < (select auth.uid())::text || '0'
             and o.created_at > now() - interval '30 days') < 60;
$function$;

create or replace function public.can_upload_resident_avatar(p_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.profiles p
                  where p.id = (select auth.uid()) and p.role = 'resident' and p.account_status = 'active')
     and array_length(storage.foldername(p_name), 1) = 1
     and storage.filename(p_name) ~ '^avatar-[0-9]+\.(jpg|jpeg|png|webp)$'
     and (select count(*) from storage.objects o
           where o.bucket_id = 'worker-media' and o.name collate "C" >= (select auth.uid())::text || '/' and o.name collate "C" < (select auth.uid())::text || '0') < 20;
$function$;
