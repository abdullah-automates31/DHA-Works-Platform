-- Migration 0146 (23 Dec 2026): three corrections to the DHA fee (owner decisions, 23 Dec 2026).
--
-- 1. Waiving a due that was partly paid gave the paid part back as credit for the next due. Now only the unpaid rest is waived
--    (worker_dues.waived_amount) and the paid part stays paid for that job. The waived sums on the dashboard and in Analytics follow.
-- 2. The fee became a due only when the worker recorded the cash, so a worker who never recorded it paid nothing. Now the fee is charged
--    3 days after the job is completed (setting cash_missing_fee_days, 0 = never; Settings, DHA fee and dues). Not while a report or a
--    cancellation request of that job waits for staff. A job has one due at most, and staff cancelling the job takes the fee away again.
-- 3. "Cash this week" started on Monday at 05:00 Karachi and took off the fee also when it was waived.

-- 1. The waived part of a due -----------------------------------------------------------------------------------------------------------
alter table public.worker_dues add column if not exists waived_amount integer;
update public.worker_dues set waived_amount = amount where waived_at is not null and waived_amount is null;
alter table public.worker_dues drop constraint if exists worker_dues_waived_amount_check;
alter table public.worker_dues add constraint worker_dues_waived_amount_check
  check ((waived_at is null) = (waived_amount is null) and (waived_amount is null or waived_amount between 1 and amount));
comment on column public.worker_dues.waived_amount is 'The part staff waived: what was unpaid at that moment. The rest of the amount was paid and stays paid.';

create or replace function private.dues_rows(p_worker uuid DEFAULT NULL::uuid)
 RETURNS TABLE(worker_id uuid, due_id uuid, job_id uuid, amount integer, accrued_at timestamp with time zone, due_at timestamp with time zone, waived boolean, paid integer, remaining integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with conf as (
    select dp.worker_id, sum(dp.amount)::bigint as total
      from public.dues_payments dp
     where dp.status = 'confirmed' and (p_worker is null or dp.worker_id = p_worker)
     group by dp.worker_id
  ), d as (
    select wd.id, wd.worker_id, wd.job_id, wd.amount, wd.accrued_at, wd.due_at, (wd.waived_at is not null) as waived,
           wd.amount - coalesce(wd.waived_amount, 0) as charged,   -- 0146: a waived due still costs the part that was paid
           coalesce(sum(wd.amount - coalesce(wd.waived_amount, 0))
                    over (partition by wd.worker_id order by wd.accrued_at, wd.id
                          rows between unbounded preceding and 1 preceding), 0) as before_sum
      from public.worker_dues wd
     where p_worker is null or wd.worker_id = p_worker
  )
  select d.worker_id, d.id, d.job_id, d.amount, d.accrued_at, d.due_at, d.waived,
         least(d.charged, greatest(0, coalesce(c.total, 0) - d.before_sum))::integer,
         (case when d.waived then 0
               else d.amount - least(d.amount, greatest(0, coalesce(c.total, 0) - d.before_sum)) end)::integer
    from d left join conf c on c.worker_id = d.worker_id;
$function$;

create or replace function private.dues_workers(p_worker uuid DEFAULT NULL::uuid)
 RETURNS TABLE(worker_id uuid, owed integer, overdue integer, next_due_at timestamp with time zone, overdue_since timestamp with time zone, paid_total integer, pending_total integer, pending_count integer, credit integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with agg as (
    select r.worker_id,
           coalesce(sum(r.remaining), 0)::integer as owed,
           coalesce(sum(r.remaining) filter (where r.due_at < now()), 0)::integer as overdue,
           min(r.due_at) filter (where r.remaining > 0) as next_due_at,
           min(r.due_at) filter (where r.remaining > 0 and r.due_at < now()) as overdue_since,
           coalesce(sum(case when r.waived then r.paid else r.amount end), 0)::bigint as accrued_total
      from private.dues_rows(p_worker) r
     group by r.worker_id
  ), pay as (
    select dp.worker_id,
           coalesce(sum(dp.amount) filter (where dp.status = 'confirmed'), 0)::bigint as confirmed,
           coalesce(sum(dp.amount) filter (where dp.status = 'pending'), 0)::integer as pending_total,
           (count(*) filter (where dp.status = 'pending'))::integer as pending_count
      from public.dues_payments dp
     where p_worker is null or dp.worker_id = p_worker
     group by dp.worker_id
  ), ids as (
    select a.worker_id from agg a union select p.worker_id from pay p
  )
  select i.worker_id, coalesce(a.owed, 0), coalesce(a.overdue, 0), a.next_due_at, a.overdue_since,
         coalesce(p.confirmed, 0)::integer, coalesce(p.pending_total, 0), coalesce(p.pending_count, 0),
         greatest(0, coalesce(p.confirmed, 0) - coalesce(a.accrued_total, 0))::integer
    from ids i
    left join agg a on a.worker_id = i.worker_id
    left join pay p on p.worker_id = i.worker_id;
$function$;

create or replace function public.my_payment_detail(p_payment uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  p public.dues_payments;
  v_start bigint;
  v_end bigint;
  v_dues_total bigint;
  v_covers jsonb;
begin
  if v_uid is null or not exists (select 1 from public.profiles pr where pr.id = v_uid and pr.role = 'worker') then
    raise exception 'not available' using errcode = '42501';
  end if;
  select * into p from public.dues_payments d where d.id = p_payment and d.worker_id = v_uid;
  if not found then
    raise exception 'this payment was not found';
  end if;

  -- a waived due counts with the part that was paid (0146)
  select coalesce(sum(wd.amount - coalesce(wd.waived_amount, 0)), 0) into v_dues_total
    from public.worker_dues wd where wd.worker_id = v_uid;

  -- where this payment's stretch starts in the pool (null: it paid nothing)
  if p.status = 'confirmed' then
    select coalesce(sum(d.amount), 0) into v_start
      from public.dues_payments d
     where d.worker_id = v_uid and d.status = 'confirmed' and (d.created_at, d.id) < (p.created_at, p.id);
  elsif p.status = 'pending' then
    select coalesce(sum(d.amount) filter (where d.status = 'confirmed'), 0)
         + coalesce(sum(d.amount) filter (where d.status = 'pending' and (d.created_at, d.id) < (p.created_at, p.id)), 0)
      into v_start
      from public.dues_payments d where d.worker_id = v_uid;
  end if;
  v_end := v_start + p.amount;

  if v_start is not null then
    with d as (
      select wd.id, wd.job_id, wd.amount as fee, wd.amount - coalesce(wd.waived_amount, 0) as amount, wd.due_at, wd.accrued_at,
             coalesce(sum(wd.amount - coalesce(wd.waived_amount, 0))
                      over (order by wd.accrued_at, wd.id rows between unbounded preceding and 1 preceding), 0) as s
        from public.worker_dues wd
       where wd.worker_id = v_uid
    )
    select jsonb_agg(jsonb_build_object(
             'due_id', d.id, 'job_id', j.id, 'code', j.code, 'title', j.title, 'phase', j.phase, 'lane', j.lane,
             'completed_at', j.completed_at, 'fee', d.fee, 'covered', (least(v_end, d.s + d.amount) - greatest(v_start, d.s))::integer,
             'accrued_at', d.accrued_at, 'due_at', d.due_at) order by d.s)
      into v_covers
      from d join public.jobs j on j.id = d.job_id
     where least(v_end, d.s + d.amount) > greatest(v_start, d.s);
  end if;

  return jsonb_build_object(
    'payment', jsonb_build_object(
      'id', p.id, 'amount', p.amount, 'method', p.method, 'reference', p.reference, 'status', p.status,
      'created_at', p.created_at, 'decided_at', p.decided_at, 'reason', p.decision_reason,
      'by_staff', p.created_by <> v_uid, 'proof_path', p.proof_path),
    'covers', coalesce(v_covers, '[]'::jsonb),
    'credit', case when v_start is null then 0 else greatest(0, v_end - greatest(v_start, v_dues_total))::integer end,
    'projected', p.status = 'pending');
end;
$function$;

create or replace function public.my_due_detail(p_due uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  r record;
begin
  if v_uid is null or not exists (select 1 from public.profiles p where p.id = v_uid and p.role = 'worker') then
    raise exception 'not available' using errcode = '42501';
  end if;
  select d.id, d.job_id, d.quote_id, d.amount, d.accrued_at, d.due_at, d.waive_reason, x.paid, x.remaining, x.waived
    into r
    from public.worker_dues d
    join private.dues_rows(v_uid) x on x.due_id = d.id
   where d.id = p_due and d.worker_id = v_uid;
  if not found then
    raise exception 'this due was not found';
  end if;
  return jsonb_build_object(
    'due', jsonb_build_object(
      'id', r.id, 'fee', r.amount, 'paid', r.paid, 'remaining', r.remaining, 'accrued_at', r.accrued_at, 'due_at', r.due_at,
      'status', case when r.waived then 'waived' when r.remaining = 0 then 'paid' when r.due_at < now() then 'overdue' else 'due' end,
      'waive_reason', r.waive_reason),
    'job', (select jsonb_build_object('id', j.id, 'code', j.code, 'title', j.title, 'description', j.description, 'category', c.name,
                                      'phase', j.phase, 'lane', j.lane, 'completed_at', j.completed_at, 'scheduled_start', j.scheduled_start)
              from public.jobs j join public.categories c on c.id = j.category_id where j.id = r.job_id),
    'money', (select jsonb_build_object('labour', q.labour, 'materials', q.materials, 'total', q.total, 'fee', q.dha_fee,
                                        'earned', q.total - q.dha_fee + case when r.waived then r.amount - r.paid else 0 end, 'cash_recorded', cr.worker_amount, 'cash_recorded_at', cr.worker_recorded_at)
                from public.quotes q left join public.cash_records cr on cr.job_id = r.job_id where q.id = r.quote_id),
    'owed_total', (private.dues_summary(v_uid) ->> 'owed')::integer);
end;
$function$;

create or replace function public.admin_dues_waive(p_due uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := auth.uid();
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_d public.worker_dues;
  v_remaining integer;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if not private.admin_fresh() then
    raise exception 'confirm with a new code' using errcode = 'P0001';
  end if;
  if v_reason is null or char_length(v_reason) < 3 or char_length(v_reason) > 300 then
    raise exception 'give a reason (3 to 300 characters)';
  end if;
  -- One change to this worker's dues at a time, then read the due as it is now.
  perform pg_advisory_xact_lock(hashtextextended('dues:' || (select d.worker_id from public.worker_dues d where d.id = p_due)::text, 0));
  select * into v_d from public.worker_dues where id = p_due for update;
  if not found then
    raise exception 'this due does not exist';
  end if;
  if v_d.waived_at is not null then
    raise exception 'this due was already waived';
  end if;
  select r.remaining into v_remaining from private.dues_rows(v_d.worker_id) r where r.due_id = p_due;
  if coalesce(v_remaining, 0) = 0 then
    raise exception 'this due is already paid';
  end if;
  -- Only the unpaid rest is waived; what was paid stays paid for this job (owner decision, 23 Dec 2026).
  update public.worker_dues set waived_at = now(), waived_by = v_uid, waive_reason = v_reason, waived_amount = v_remaining
   where id = p_due and waived_at is null;
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (v_uid, 'dues_waived', 'worker_dues', p_due::text,
          jsonb_build_object('worker_id', v_d.worker_id, 'amount', v_d.amount, 'remaining', v_remaining),
          jsonb_build_object('waived', true, 'waived_amount', v_remaining), v_reason);
end;
$function$;

create or replace function private.dashboard_fees()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with w as (
    select x.owed, least(x.pending_total, x.owed) as awaiting, x.credit
      from private.dues_workers(null) x
  )
  select jsonb_build_object(
    'generated',   (select coalesce(sum(wd.amount), 0) from public.worker_dues wd),
    'waived',      (select coalesce(sum(wd.waived_amount), 0) from public.worker_dues wd),
    'waived_count',(select count(*) from public.worker_dues wd where wd.waived_at is not null),
    'collected',   (select coalesce(sum(dp.amount), 0) from public.dues_payments dp where dp.status = 'confirmed'),
    'collected_today', (select coalesce(sum(dp.amount), 0) from public.dues_payments dp
                         where dp.status = 'confirmed'
                           and dp.decided_at >= (date_trunc('day', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi'),
    'collected_month', (select coalesce(sum(dp.amount), 0) from public.dues_payments dp
                         where dp.status = 'confirmed'
                           and dp.decided_at >= (date_trunc('month', now() at time zone 'Asia/Karachi')) at time zone 'Asia/Karachi'),
    'credit',      (select coalesce(sum(w.credit), 0) from w),
    'awaiting',    (select coalesce(sum(w.awaiting), 0) from w),
    'awaiting_count', (select count(*) from public.dues_payments dp where dp.status = 'pending'),
    'outstanding', (select coalesce(sum(w.owed - w.awaiting), 0) from w));
$function$;

create or replace function private.analytics_money(f timestamp with time zone, t timestamp with time zone)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with acc as (
    select j.status, q.total from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
     where q.decided_at >= f and q.decided_at < t
  ),
  pay as (
    select dp.method, dp.status, dp.amount from public.dues_payments dp where dp.decided_at >= f and dp.decided_at < t
  )
  select jsonb_build_object(
    'accepted_value', (select coalesce(sum(total), 0) from acc),
    'accepted_value_cancelled', (select coalesce(sum(total), 0) from acc where status = 'cancelled'),
    'booked', (select count(*) from acc),
    'completed_value', (select coalesce(sum(q.total), 0) from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
                         where j.completed_at >= f and j.completed_at < t),
    'fees_accrued', (select coalesce(sum(wd.amount), 0) from public.worker_dues wd where wd.accrued_at >= f and wd.accrued_at < t),
    'fees_accrued_count', (select count(*) from public.worker_dues wd where wd.accrued_at >= f and wd.accrued_at < t),
    'fees_waived', (select coalesce(sum(wd.waived_amount), 0) from public.worker_dues wd where wd.waived_at >= f and wd.waived_at < t),
    'fees_waived_count', (select count(*) from public.worker_dues wd where wd.waived_at >= f and wd.waived_at < t),
    'fees_collected', (select coalesce(sum(amount), 0) from pay where status = 'confirmed'),
    'fees_collected_count', (select count(*) from pay where status = 'confirmed'),
    'collected_by_method', (select coalesce(jsonb_object_agg(m.method, m.total), '{}'::jsonb)
                              from (select method, sum(amount) as total from pay where status = 'confirmed' group by method) m),
    'payments_rejected', (select count(*) from pay where status = 'rejected'),
    'payments_rejected_sum', (select coalesce(sum(amount), 0) from pay where status = 'rejected'));
$function$;

create or replace function private.analytics_money_series(f timestamp with time zone, t timestamp with time zone, g text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('b', to_char(b.b, 'YYYY-MM-DD'), 'accrued', coalesce(a.n, 0),
                                               'collected', coalesce(c.n, 0), 'waived', coalesce(w.n, 0), 'accepted_value', coalesce(v.n, 0))
                            order by b.b), '[]'::jsonb)
    from private.analytics_buckets(f, t, g) b
    left join (select date_trunc(g, wd.accrued_at at time zone 'Asia/Karachi') as k, sum(wd.amount) as n from public.worker_dues wd
                where wd.accrued_at >= f and wd.accrued_at < t group by 1) a on a.k = b.b
    left join (select date_trunc(g, dp.decided_at at time zone 'Asia/Karachi') as k, sum(dp.amount) as n from public.dues_payments dp
                where dp.status = 'confirmed' and dp.decided_at >= f and dp.decided_at < t group by 1) c on c.k = b.b
    left join (select date_trunc(g, wd.waived_at at time zone 'Asia/Karachi') as k, sum(wd.waived_amount) as n from public.worker_dues wd
                where wd.waived_at >= f and wd.waived_at < t group by 1) w on w.k = b.b
    left join (select date_trunc(g, q.decided_at at time zone 'Asia/Karachi') as k, sum(q.total) as n
                 from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
                where q.decided_at >= f and q.decided_at < t group by 1) v on v.k = b.b;
$function$;

create or replace function private.analytics_day_metrics(f timestamp with time zone, t timestamp with time zone)
 RETURNS TABLE(day date, metric text, amount numeric, samples numeric[])
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with c as materialized (
    select private.karachi_day(p.posted_at) as day, p.*,
           case when p.completed_at is not null then 'completed'
                when p.status = 'cancelled' then 'cancelled'
                when p.status = 'expired' and p.no_visit then 'closed_no_visit'
                when p.status = 'expired' then 'expired_unbooked'
                when p.status = 'disputed' then 'disputed'
                else 'active' end as outcome
      from (select j.id, j.status, j.posted_at, j.started_at, j.completed_at, j.accepted_quote_id, bq.decided_at,
                   exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = 'closed_no_visit') as no_visit,
                   (select min(q.created_at) from public.quotes q where q.job_id = j.id) as first_quote,
                   exists (select 1 from public.cash_records cr where cr.job_id = j.id and cr.worker_recorded_at is not null) as paid,
                   exists (select 1 from public.reviews r where r.job_id = j.id and r.hidden_at is null) as reviewed
              from public.jobs j left join public.quotes bq on bq.id = j.accepted_quote_id
             where j.status <> 'draft' and j.posted_at >= f and j.posted_at < t) p
  ),
  cohort as (
    select c.day, count(*) as posted,
           count(*) filter (where outcome = 'completed') as o_completed,
           count(*) filter (where outcome = 'cancelled') as o_cancelled,
           count(*) filter (where outcome = 'closed_no_visit') as o_no_visit,
           count(*) filter (where outcome = 'expired_unbooked') as o_expired,
           count(*) filter (where outcome = 'disputed') as o_disputed,
           count(*) filter (where outcome = 'active') as o_active,
           count(*) filter (where first_quote is not null) as f_quoted,
           count(*) filter (where accepted_quote_id is not null) as f_booked,
           count(*) filter (where started_at is not null) as f_started,
           count(*) filter (where c.paid) as f_paid,
           count(*) filter (where c.reviewed) as f_reviewed,
           array_agg(extract(epoch from first_quote - posted_at)::numeric) filter (where first_quote is not null) as s_first_quote,
           array_agg(extract(epoch from decided_at - posted_at)::numeric) filter (where decided_at is not null) as s_booking,
           array_agg(extract(epoch from completed_at - started_at)::numeric) filter (where completed_at is not null and started_at is not null) as s_visit
      from c group by c.day
  ),
  booked as (
    select private.karachi_day(q.decided_at) as day, count(*) as n, sum(q.total) as v, sum(q.total) filter (where j.status = 'cancelled') as v_cancelled
      from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
     where q.decided_at >= f and q.decided_at < t group by 1
  ),
  done as (
    select private.karachi_day(j.completed_at) as day, count(*) as n, sum(q.total) as v
      from public.jobs j left join public.quotes q on q.id = j.accepted_quote_id
     where j.completed_at >= f and j.completed_at < t group by 1
  )
  select x.day, m.metric, coalesce(m.amount, 0), m.samples
    from cohort x cross join lateral (values
      ('posted', x.posted::numeric, null::numeric[]), ('cohort:completed', x.o_completed, null), ('cohort:cancelled', x.o_cancelled, null),
      ('cohort:closed_no_visit', x.o_no_visit, null), ('cohort:expired_unbooked', x.o_expired, null), ('cohort:disputed', x.o_disputed, null),
      ('cohort:active', x.o_active, null), ('funnel:quoted', x.f_quoted, null), ('funnel:booked', x.f_booked, null),
      ('funnel:started', x.f_started, null), ('funnel:paid', x.f_paid, null), ('funnel:reviewed', x.f_reviewed, null),
      ('speed:first_quote', cardinality(x.s_first_quote), x.s_first_quote), ('speed:booking', cardinality(x.s_booking), x.s_booking),
      ('speed:visit_to_completion', cardinality(x.s_visit), x.s_visit)) m(metric, amount, samples)
   where m.amount <> 0
  union all
  select b.day, m.metric, m.amount, null
    from booked b cross join lateral (values ('booked', b.n::numeric), ('accepted_value', b.v), ('accepted_value_cancelled', b.v_cancelled)) m(metric, amount)
   where m.amount <> 0
  union all
  select d.day, m.metric, m.amount, null
    from done d cross join lateral (values ('completed', d.n::numeric), ('completed_value', d.v)) m(metric, amount) where m.amount <> 0
  union all
  select private.karachi_day(cr.worker_recorded_at), 'paid', count(*), null
    from public.cash_records cr where cr.worker_recorded_at >= f and cr.worker_recorded_at < t group by 1
  union all
  select a.day, m.metric, m.amount, null
    from (select private.karachi_day(wd.accrued_at) as day, sum(wd.amount) as v, count(*) as n from public.worker_dues wd
           where wd.accrued_at >= f and wd.accrued_at < t group by 1) a
   cross join lateral (values ('fees_accrued', a.v::numeric), ('fees_accrued_count', a.n)) m(metric, amount)
  union all
  select a.day, m.metric, m.amount, null
    from (select private.karachi_day(wd.waived_at) as day, sum(wd.waived_amount) as v, count(*) as n from public.worker_dues wd
           where wd.waived_at >= f and wd.waived_at < t group by 1) a
   cross join lateral (values ('fees_waived', a.v::numeric), ('fees_waived_count', a.n)) m(metric, amount)
  union all
  select a.day, m.metric, m.amount, null
    from (select private.karachi_day(dp.decided_at) as day, dp.method, sum(dp.amount) as v, count(*) as n from public.dues_payments dp
           where dp.status = 'confirmed' and dp.decided_at >= f and dp.decided_at < t group by 1, 2) a
   cross join lateral (values ('collected:' || a.method, a.v::numeric), ('collected_count:' || a.method, a.n)) m(metric, amount)
  union all
  select a.day, m.metric, m.amount, null
    from (select private.karachi_day(dp.decided_at) as day, sum(dp.amount) as v, count(*) as n from public.dues_payments dp
           where dp.status = 'rejected' and dp.decided_at >= f and dp.decided_at < t group by 1) a
   cross join lateral (values ('payments_rejected_sum', a.v::numeric), ('payments_rejected', a.n)) m(metric, amount);
$function$;

create or replace function public.admin_analytics_export(p_kind text, p_range text DEFAULT '30d'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  w record;
  v_uid uuid := auth.uid();
  v_rows jsonb;
  v_n int;
  v_cut boolean;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('jobs', 'workers', 'residents', 'dues', 'payments', 'audit') then
    raise exception 'unknown export' using errcode = '22023';
  end if;
  select * into w from private.analytics_window(p_range, now());
  if (select count(*) from public.audit_log a
       where a.actor_id = v_uid and a.action = 'analytics_exported' and a.created_at > now() - interval '1 hour') >= 10 then
    raise exception 'export limit reached' using errcode = '54000';
  end if;

  case p_kind
    when 'jobs' then
      select jsonb_agg(to_jsonb(x) order by x.posted desc, x.code) into v_rows from (
        select j.code, j.status::text as status, c.name as category, j.phase, j.posted_at as posted, q.decided_at as booked,
               j.started_at as started, j.completed_at as completed,
               (select min(e.created_at) from public.job_events e where e.job_id = j.id
                  and e.event_type in ('cancelled', 'cancelled_by_staff', 'expired', 'closed_no_visit')) as closed,
               case when j.completed_at is not null then 'completed'
                    when j.status = 'cancelled' then 'cancelled'
                    when j.status = 'expired' and exists (select 1 from public.job_events e where e.job_id = j.id and e.event_type = 'closed_no_visit') then 'closed without a visit'
                    when j.status = 'expired' then 'expired without a booking'
                    when j.status = 'disputed' then 'disputed'
                    else 'open or in progress' end as outcome,
               q.total as accepted_value, wp.code as worker_code, wp.full_name as worker_name, rp.code as resident_code
          from public.jobs j
          join public.categories c on c.id = j.category_id
          left join public.quotes q on q.id = j.accepted_quote_id
          left join public.profiles wp on wp.id = j.accepted_worker_id
          left join public.profiles rp on rp.id = j.resident_id
         where j.status <> 'draft' and j.posted_at >= w.w_from and j.posted_at < w.w_to
         order by j.posted_at desc, j.code
         limit 10001) x;
    when 'workers' then
      select jsonb_agg(to_jsonb(x) order by x.registered desc, x.code) into v_rows from (
        select p.code, p.full_name as name, p.verification_status::text as verification, p.account_status::text as account,
               (select string_agg(c.name, '; ' order by c.name) from public.worker_categories wc
                  join public.categories c on c.id = wc.category_id where wc.worker_id = p.id) as categories,
               (select string_agg(wa.phase::text, '; ' order by wa.phase) from public.worker_areas wa where wa.worker_id = p.id) as phases,
               p.created_at as registered,
               (select min(v.decided_at) from public.verification_decisions v where v.profile_id = p.id and v.decision = 'approve') as first_approved,
               (select count(*) from public.jobs j where j.accepted_worker_id = p.id and j.completed_at is not null) as completed_jobs,
               wd.rating_avg as rating, wd.rating_count as reviews
          from public.profiles p
          left join public.worker_details wd on wd.profile_id = p.id
         where p.role = 'worker' and p.created_at >= w.w_from and p.created_at < w.w_to
         order by p.created_at desc, p.code
         limit 10001) x;
    when 'residents' then
      select jsonb_agg(to_jsonb(x) order by x.registered desc, x.code) into v_rows from (
        select p.code, p.full_name as name, p.verification_status::text as verification, p.account_status::text as account,
               p.created_at as registered,
               (select min(v.decided_at) from public.verification_decisions v where v.profile_id = p.id and v.decision = 'approve') as first_approved,
               (select count(*) from public.jobs j where j.resident_id = p.id and j.status <> 'draft') as jobs_posted
          from public.profiles p
         where p.role = 'resident' and p.created_at >= w.w_from and p.created_at < w.w_to
         order by p.created_at desc, p.code
         limit 10001) x;
    when 'dues' then
      select jsonb_agg(to_jsonb(x) order by x.accrued desc, x.job_code) into v_rows from (
        select p.code as worker_code, p.full_name as worker_name, j.code as job_code, d.amount, d.accrued_at as accrued,
               d.due_at as due, d.waived_at as waived, d.waived_amount
          from public.worker_dues d
          join public.profiles p on p.id = d.worker_id
          join public.jobs j on j.id = d.job_id
         where d.accrued_at >= w.w_from and d.accrued_at < w.w_to
         order by d.accrued_at desc, j.code
         limit 10001) x;
    when 'payments' then
      select jsonb_agg(to_jsonb(x) order by x.sent desc, x.worker_code) into v_rows from (
        select p.code as worker_code, p.full_name as worker_name, dp.amount, dp.method, dp.status, dp.created_at as sent,
               dp.decided_at as decided, sp.full_name as decided_by
          from public.dues_payments dp
          join public.profiles p on p.id = dp.worker_id
          left join public.profiles sp on sp.id = dp.decided_by
         where dp.created_at >= w.w_from and dp.created_at < w.w_to
         order by dp.created_at desc, p.code
         limit 10001) x;
    when 'audit' then
      select jsonb_agg(to_jsonb(x) order by x.time desc, x.id desc) into v_rows from (
        select a.id, a.created_at as time, coalesce(p.code, p.full_name, case when a.actor_id is null then 'System' else 'Former account' end) as who,
               p.role::text as role, a.action, a.table_name, a.record_id
          from public.audit_log a
          left join public.profiles p on p.id = a.actor_id
         where a.created_at >= w.w_from and a.created_at < w.w_to
         order by a.created_at desc, a.id desc
         limit 10001) x;
  end case;

  v_rows := coalesce(v_rows, '[]'::jsonb);
  v_n := jsonb_array_length(v_rows);
  v_cut := v_n > 10000;
  if v_cut then
    v_rows := v_rows - 10000;   -- drop the 10,001st row (it only proved there were more)
    v_n := 10000;
  end if;

  insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
  values (v_uid, 'analytics_exported', null, p_kind,
          jsonb_build_object('kind', p_kind, 'range', coalesce(p_range, '30d'), 'rows', v_n, 'truncated', v_cut));

  return jsonb_build_object('kind', p_kind, 'range', coalesce(p_range, '30d'), 'day_from', w.day_from, 'day_to', w.day_to,
                            'columns', case p_kind
                              when 'jobs' then '["code","status","outcome","category","phase","posted","booked","started","completed","closed","accepted_value","worker_code","worker_name","resident_code"]'::jsonb
                              when 'workers' then '["code","name","verification","account","categories","phases","registered","first_approved","completed_jobs","rating","reviews"]'::jsonb
                              when 'residents' then '["code","name","verification","account","registered","first_approved","jobs_posted"]'::jsonb
                              when 'dues' then '["worker_code","worker_name","job_code","amount","accrued","due","waived","waived_amount"]'::jsonb
                              when 'payments' then '["worker_code","worker_name","amount","method","status","sent","decided","decided_by"]'::jsonb
                              when 'audit' then '["id","time","who","role","action","table_name","record_id"]'::jsonb
                            end,
                            'rows', v_rows, 'count', v_n, 'truncated', v_cut);
end;
$function$;

-- 2. The fee when the cash was not recorded ---------------------------------------------------------------------------------------------
create or replace function private.rule_registry()
 RETURNS TABLE(key text, grp text, label text, def numeric, lo numeric, hi numeric, is_int boolean, ord integer)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select * from (values
    ('job_expiry_hours',         'jobs',    'Open jobs expire after (hours)',                      24::numeric,  6::numeric, 168::numeric, true,  1),
    ('job_expiry_reminder_hours','jobs',    'Reminder to the resident after (hours)',              20::numeric,  1::numeric, 167::numeric, true,  2),
    ('max_job_photos',           'jobs',    'Photos per job (maximum)',                             6::numeric,  1::numeric,  10::numeric, true,  3),
    ('stuck_scheduled_hours',    'jobs',    'Scheduled job counts as stuck after (hours)',         24::numeric,  1::numeric, 168::numeric, true,  4),
    ('stuck_in_progress_hours',  'jobs',    'Job in progress counts as stuck after (hours)',       48::numeric,  1::numeric, 336::numeric, true,  5),
    ('stuck_cash_hours',         'jobs',    'Cash not recorded counts as stuck after (hours)',     48::numeric,  1::numeric, 336::numeric, true,  6),
    ('time_request_max_rounds',  'jobs',    'Times a customer can ask for another arrival time (per quote)', 3::numeric, 0::numeric, 5::numeric, true, 7),
    ('busy_estimate_window_hours','jobs',   'A busy worker must say how long the current job takes if the visit is within (hours)', 6::numeric, 1::numeric, 24::numeric, true, 8),
    ('visit_auto_close_days',     'jobs',    'Close a scheduled job nobody visited after (days, 0 = never)', 0::numeric, 0::numeric, 30::numeric, true, 9),
    ('top_rated_min_jobs',       'workers', 'Completed jobs needed for Top rated',                 10::numeric,  1::numeric, 500::numeric, true,  1),
    ('top_rated_min_rating',     'workers', 'Average rating needed for Top rated',                4.5::numeric,  1::numeric,   5::numeric, false, 2),
    ('dha_fee_percent',          'dues',    'DHA fee (% of the worker''s labour price)',           20::numeric,  0::numeric,  60::numeric, false, 1),
    ('dha_fee_min',              'dues',    'Smallest DHA fee per job (Rs)',                       50::numeric,  0::numeric, 5000::numeric, true,  2),
    ('dues_due_days',            'dues',    'Days a worker has to pay a due',                       5::numeric,  1::numeric,  30::numeric, true,  3),
    ('cash_missing_fee_days',    'dues',    'Charge the fee when a worker has not recorded the cash after (days, 0 = never)', 3::numeric, 0::numeric, 30::numeric, true, 4)
  ) as t(key, grp, label, def, lo, hi, is_int, ord);
$function$;

-- Settings that tell a customer there is a fee. The list stood in two places (the rule on the table and get_setting); now both ask this function.
create or replace function public.is_fee_setting(p_key text)
returns boolean
language sql immutable set search_path = ''
as $$
  select p_key = any (array['dha_fee_percent', 'dha_fee_min', 'dues_due_days', 'dues_pay_to', 'cash_missing_fee_days',
                            'overdue_dues_pause_quotes', 'overdue_dues_pause_grace_days', 'overdue_dues_pause_min_amount']);
$$;
revoke all on function public.is_fee_setting(text) from public, anon;
grant execute on function public.is_fee_setting(text) to authenticated;

drop policy if exists app_settings_read on public.app_settings;
create policy app_settings_read on public.app_settings for select to authenticated
  using (not public.is_fee_setting(key)
         or public.is_admin()
         or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'worker'));

create or replace function public.get_setting(p_key text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select s.value
    from public.app_settings s
   where s.key = p_key
     and (not public.is_fee_setting(s.key)
          or public.is_admin()
          or exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'worker'));
$function$;

create or replace function private.charge_missing_cash()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_days integer := private.setting_int('cash_missing_fee_days', 3);
  v_due_at timestamptz := now() + make_interval(days => private.setting_int('dues_due_days', 5));
  v_due uuid;
  v_n integer := 0;
  r record;
begin
  if v_days <= 0 then
    return 0;
  end if;
  for r in
    select j.id, j.code, j.accepted_worker_id as worker_id, j.accepted_quote_id as quote_id, q.dha_fee
      from public.jobs j join public.quotes q on q.id = j.accepted_quote_id
     where j.status = 'completed' and j.completed_at + make_interval(days => v_days) <= now() and q.dha_fee > 0
       and not exists (select 1 from public.worker_dues d where d.job_id = j.id)
       and not exists (select 1 from public.cancellation_requests c where c.job_id = j.id and c.status = 'pending')
       and not exists (select 1 from public.reports rp where rp.job_id = j.id and rp.status <> 'resolved')
     order by j.accepted_worker_id, j.id
       for no key update of j skip locked   -- a notice about the job may still be written by someone who holds the dues lock
  loop
    perform pg_advisory_xact_lock(hashtextextended('dues:' || r.worker_id::text, 0));
    insert into public.worker_dues (worker_id, job_id, quote_id, amount, due_at)
    values (r.worker_id, r.id, r.quote_id, r.dha_fee, v_due_at)
    on conflict (job_id) do nothing
    returning id into v_due;
    if v_due is null then
      continue;
    end if;
    -- Only in the audit log: job_events can be read by the customer, who must not learn about the fee.
    insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
    values (null, 'dues_charged_no_cash', 'worker_dues', v_due::text,
            jsonb_build_object('worker_id', r.worker_id, 'job', r.code, 'amount', r.dha_fee, 'days', v_days));
    perform private.notify(r.worker_id, 'dues_warning', null, jsonb_build_object('auto', true, 'job_code', r.code, 'message',
      format('You completed job %s but did not record the cash. The DHA fee of Rs %s is now in My Dues. Please record the cash on the job screen.',
             r.code, r.dha_fee)));
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke all on function private.charge_missing_cash() from public, anon, authenticated, service_role;
select cron.schedule('dw-missing-cash-fee', '25 * * * *', 'select private.charge_missing_cash();');

create or replace function private.settle_cash(p_job uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_cash public.cash_records;
  v_job public.jobs;
  v_fee integer;
  v_due timestamptz;
begin
  select * into v_cash from public.cash_records where job_id = p_job;
  if v_cash.worker_amount is null then
    return;
  end if;
  select * into v_job from public.jobs where id = p_job for update;
  if v_job.status <> 'completed' then
    return;
  end if;

  -- The worker's amount is final. The gap against the quote stays on cash_records for staff; the resident
  -- can still file a report or rate the worker low.
  update public.cash_records
     set matched = (resident_amount is null or resident_amount = worker_amount),
         quote_difference = worker_amount - agreed_amount
   where job_id = p_job;
  update public.jobs set status = 'cash_collected', stuck_since = null, stuck_reason = null where id = p_job;
  update public.worker_details set jobs_done = jobs_done + 1 where profile_id = v_job.accepted_worker_id;

  -- DHA's fee is inside that cash, in the worker's hands: it becomes a due (none when the fee is 0).
  select q.dha_fee into v_fee from public.quotes q where q.id = v_job.accepted_quote_id;
  v_fee := coalesce(v_fee, 0);
  if v_fee > 0 then
    v_due := now() + make_interval(days => private.setting_int('dues_due_days', 5));
    insert into public.worker_dues (worker_id, job_id, quote_id, amount, due_at)
    values (v_job.accepted_worker_id, p_job, v_job.accepted_quote_id, v_fee, v_due)
    on conflict (job_id) do nothing;
    -- The fee may already be there (private.charge_missing_cash): then its own date and state count.
    select d.due_at, case when d.waived_at is null then d.amount else 0 end into v_due, v_fee
      from public.worker_dues d where d.job_id = p_job;
  end if;

  perform private.record(p_job, 'cash_collected', null,
    jsonb_build_object('worker_amount', v_cash.worker_amount, 'difference', v_cash.worker_amount - v_cash.agreed_amount));
  perform private.notify(v_job.resident_id, 'rate_worker', p_job, jsonb_build_object('title', v_job.title));
  perform private.notify(v_job.accepted_worker_id, 'cash_collected', p_job,
    jsonb_build_object('title', v_job.title, 'dha_fee', v_fee, 'due_at', case when v_fee > 0 then v_due end));
end;
$function$;

create or replace function private.cancel_job(p_job uuid, p_actor uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_job public.jobs;
begin
  select * into v_job from public.jobs where id = p_job for update;
  if not found then
    raise exception 'no such job';
  end if;
  if v_job.status not in ('open', 'interested', 'quoted', 'scheduled', 'in_progress', 'completed', 'disputed') then
    raise exception 'a job that is % cannot be cancelled', replace(v_job.status::text, '_', ' ');
  end if;
  update public.jobs
     set status = 'cancelled', cancelled_by = p_actor, cancel_reason = p_reason,
         under_review_reason = null, stuck_since = null, stuck_reason = null
   where id = p_job;
  update public.quotes set status = 'withdrawn', decided_at = now() where job_id = p_job and status = 'sent';
  update public.cancellation_requests
     set status = 'approved', decided_by = p_actor, decided_at = now(), decision_note = coalesce(decision_note, p_reason)
   where job_id = p_job and status = 'pending';
  -- A finished job without recorded cash may already carry the DHA fee (private.charge_missing_cash). A cancelled job costs nothing.
  if v_job.accepted_worker_id is not null then
    perform pg_advisory_xact_lock(hashtextextended('dues:' || v_job.accepted_worker_id::text, 0));
    update public.worker_dues
       set waived_at = coalesce(waived_at, now()), waived_by = coalesce(waived_by, p_actor),
           waive_reason = coalesce(waive_reason, 'The job was cancelled by DHA staff'), waived_amount = amount
     where job_id = p_job and waived_amount is distinct from amount;
    if found then
      insert into public.audit_log (actor_id, action, table_name, record_id, new_data)
      values (p_actor, 'dues_waived', 'worker_dues', (select d.id::text from public.worker_dues d where d.job_id = p_job),
              jsonb_build_object('waived', true, 'job_cancelled', v_job.code));
    end if;
  end if;
  insert into public.job_events (job_id, event_type, actor_id) values (p_job, 'cancelled_by_staff', p_actor);
  insert into public.audit_log (actor_id, action, table_name, record_id, old_data, new_data, reason)
  values (p_actor, 'job_cancelled_by_staff', 'jobs', p_job::text, jsonb_build_object('status', v_job.status),
          jsonb_build_object('status', 'cancelled'), p_reason);
  perform private.notify(v_job.resident_id, 'job_cancelled', p_job, jsonb_build_object('title', v_job.title));
  if v_job.accepted_worker_id is not null then
    perform private.notify(v_job.accepted_worker_id, 'job_cancelled', p_job, jsonb_build_object('title', v_job.title));
  end if;
end;
$function$;

-- 3. Cash this week ---------------------------------------------------------------------------------------------------------------------
create or replace function public.get_my_earnings(p_from timestamp with time zone DEFAULT (date_trunc('week'::text, (now() AT TIME ZONE 'Asia/Karachi'::text)) AT TIME ZONE 'Asia/Karachi'::text), p_to timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := private.me('worker', false);
begin
  return (
    select jsonb_build_object(
      'cash_total', coalesce((select sum(greatest(cr.worker_amount - coalesce(d.amount - coalesce(d.waived_amount, 0), q.dha_fee, 0), 0)) from public.cash_records cr
                              join public.jobs j on j.id = cr.job_id
                              left join public.quotes q on q.id = j.accepted_quote_id
                              left join public.worker_dues d on d.job_id = j.id
                              where j.accepted_worker_id = v_uid and cr.matched
                                and j.completed_at >= p_from and j.completed_at <= p_to), 0),
      'jobs_count', (select count(*) from public.cash_records cr
                     join public.jobs j on j.id = cr.job_id
                     where j.accepted_worker_id = v_uid and cr.matched
                       and j.completed_at >= p_from and j.completed_at <= p_to),
      'rating_avg', wd.rating_avg,
      'rating_count', wd.rating_count,
      'jobs_done', wd.jobs_done)
    from public.worker_details wd where wd.profile_id = v_uid);
end;
$function$;
