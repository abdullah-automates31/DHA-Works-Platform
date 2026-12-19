-- Migration 0127: the Jobs list can be filtered to the visits scheduled for TODAY (Karachi), the number on the dashboard card "Scheduled today".
--
-- Why (owner, 19 Dec 2026, from the live browser check): the card counted today's visits (status scheduled, agreed start inside today's
-- Asia/Karachi calendar day) but linked to ALL scheduled jobs (22 listed for a count of 1). admin_jobs_list(p_stage => 'scheduled_today') now
-- returns exactly the rows that count is made of, with the same day boundaries as admin_dashboard (v_today to v_tomorrow, Karachi midnight to midnight).
--
-- Nothing else changes: same signature, same grants, same columns and order; the other stages ('open', 'scheduled', 'cash_collected', 'overdue') and
-- every filter work as before. Read-only, staff only.

create or replace function public.admin_jobs_list(
  p_status public.job_status default null,
  p_phase smallint default null,
  p_category smallint default null,
  p_today boolean default false,
  p_search text default null,
  p_limit integer default 25,
  p_offset integer default 0,
  p_stage text default null
)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 50);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_today timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi';
  v_stage public.job_status[];
  v_tomorrow timestamptz := (date_trunc('day', now() at time zone 'Asia/Karachi') + interval '1 day') at time zone 'Asia/Karachi';
  v_overdue boolean := coalesce(p_stage = 'overdue', false);
  v_sched_today boolean := coalesce(p_stage = 'scheduled_today', false);
  v_like text;
  v_total integer;
  v_rows jsonb;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  v_stage := case p_stage
               when 'open' then array['open', 'interested', 'quoted']::public.job_status[]
               when 'scheduled' then array['accepted', 'scheduled']::public.job_status[]
               when 'cash_collected' then array['cash_collected', 'reviewed']::public.job_status[]
             end;
  if p_stage is not null and v_stage is null and not v_overdue and not v_sched_today then
    raise exception 'unknown stage' using errcode = '22023';
  end if;
  v_like := private.like_pattern(p_search);

  with m as (
    select j.id, j.code, j.title, j.status, j.phase, j.updated_at, c.name as category,
           rp.full_name as resident_name, wp.full_name as worker_name,
           coalesce((select q.total from public.quotes q where q.id = j.accepted_quote_id),
                    (select q.total from public.quotes q where q.job_id = j.id and q.status = 'sent' order by q.created_at desc limit 1)) as quote_total,
           (select count(*) from public.reports r where r.job_id = j.id and r.status <> 'resolved') as open_reports,
           exists (select 1 from public.cancellation_requests x where x.job_id = j.id and x.status = 'pending') as cancel_pending,
           j.under_review_reason
      from public.jobs j
      join public.categories c on c.id = j.category_id
      join public.profiles rp on rp.id = j.resident_id
      left join public.profiles wp on wp.id = j.accepted_worker_id
     where j.status <> 'draft'
       and (p_status is null or j.status = p_status)
       and (v_stage is null or j.status = any (v_stage))
       and (not v_overdue or j.id in (select o.job_id from private.overdue_visits() o))
       and (not v_sched_today or (j.status = 'scheduled' and j.scheduled_start >= v_today and j.scheduled_start < v_tomorrow))
       and (p_phase is null or j.phase = p_phase)
       and (p_category is null or j.category_id = p_category)
       and (not coalesce(p_today, false) or coalesce(j.posted_at, j.created_at) >= v_today)
       and (v_like is null or j.id in (
                    select s.id from public.jobs s where s.code ilike v_like
                    union select s.id from public.jobs s where s.title ilike v_like
                    union select s.id from public.jobs s join public.profiles p on p.id = s.resident_id where p.full_name ilike v_like
                    union select s.id from public.jobs s join public.profiles p on p.id = s.accepted_worker_id where p.full_name ilike v_like))
  ), pg as (
    select * from m order by updated_at desc, id limit v_limit offset v_offset
  )
  select (select count(*) from m),
         coalesce(jsonb_agg(jsonb_build_object(
           'id', pg.id, 'code', pg.code, 'title', pg.title, 'status', pg.status, 'phase', pg.phase, 'category', pg.category,
           'updated_at', pg.updated_at, 'resident_name', pg.resident_name, 'worker_name', pg.worker_name,
           'quote_total', pg.quote_total, 'open_reports', pg.open_reports, 'cancel_pending', pg.cancel_pending,
           'under_review_reason', pg.under_review_reason)
           order by pg.updated_at desc, pg.id), '[]'::jsonb)
    into v_total, v_rows
    from pg;

  return jsonb_build_object('total', v_total, 'rows', v_rows);
end;
$$;

revoke all on function public.admin_jobs_list(public.job_status, smallint, smallint, boolean, text, integer, integer, text) from public, anon;
grant execute on function public.admin_jobs_list(public.job_status, smallint, smallint, boolean, text, integer, integer, text) to authenticated;
