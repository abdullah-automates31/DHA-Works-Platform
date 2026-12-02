-- Migration 0091: a worker may propose any arrival time on the customer's day, as long as it is at least 30 minutes from now.
--
-- Until now an arrival time had to fall between 08:00 and 21:00 (settings visit_first_hour / visit_last_hour). Owner, 2 Dec 2026:
-- a customer posts a job at 21:33 and a worker is happy to come at 22:30 the same night, so the daytime limit is removed. The rules
-- that stay: the time is on the day the customer chose, and at least 30 minutes from now.
--
-- The two settings stay (they can still be set back), but their meaning is now "the whole of the last hour": 23 means up to 23:59.
-- Their defaults become 0 and 23, which allows every minute of the day. Only a value still at the old default (8 and 21) is changed.
-- A customer's "ask for a window" still has to end on the same day, at or before visit_last_hour:00 (so 23:00 with the new default).

update public.app_settings set value = '0'::jsonb where key = 'visit_first_hour' and value = '8'::jsonb;
update public.app_settings set value = '23'::jsonb where key = 'visit_last_hour' and value = '21'::jsonb;
update public.app_settings set description = 'Earliest arrival time a worker can propose or a customer can ask for (hour of the day, Karachi time). 0 = from midnight.'
  where key = 'visit_first_hour';
update public.app_settings set description = 'Latest arrival time: the whole of this hour counts (hour of the day, Karachi time). 23 = up to 23:59.'
  where key = 'visit_last_hour';

create or replace function private.check_arrival_time(p_job public.jobs, p_start timestamptz)
returns void
language plpgsql stable set search_path = ''
as $$
declare
  v_local timestamp := p_start at time zone 'Asia/Karachi';
  v_first integer := private.setting_int('visit_first_hour', 0);
  v_last integer := private.setting_int('visit_last_hour', 23);
  v_hour integer := extract(hour from (p_start at time zone 'Asia/Karachi'))::integer;
begin
  if p_start is null then
    raise exception 'choose a time';
  end if;
  if p_job.preferred_date is not null and v_local::date <> p_job.preferred_date then
    raise exception 'the time must be on the day the customer chose (%)', to_char(p_job.preferred_date, 'DD Mon');
  end if;
  if p_start < now() + interval '30 minutes' then
    raise exception 'choose a time at least 30 minutes from now';
  end if;
  if v_hour < v_first or v_hour > v_last then
    raise exception 'choose a time between %:00 and %:59', lpad(v_first::text, 2, '0'), lpad(v_last::text, 2, '0');
  end if;
end;
$$;
revoke all on function private.check_arrival_time(public.jobs, timestamptz) from public, anon, authenticated;
