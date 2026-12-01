-- 0089: a short permanent code for every worker (W-2001) and every resident (R-2001), like the job code DW-2001.
--
-- Owner decision (1 Dec 2026): build W-/R- codes, keep the job numbering (DW-), keep the admin job list sorted by
-- updated_at. Staff should not have to remember codes: the admin search finds a person by name, phone, CNIC or code.
--
--   * profiles.code is assigned automatically by a trigger the moment a worker or resident profile exists, from two
--     counters that start at 2001. Admin profiles get no code (null).
--   * A code is unique, permanent and never reused. Gaps are allowed (a counter number is lost if an insert rolls back).
--   * Nobody can change a code once it is set, not even through the API (no UPDATE grant on the column, and a guard
--     trigger for everyone else).
--   * Existing people are numbered oldest first in the same migration.
--   * The app roles already have table-level select on profiles, so a person can read their own code through the existing
--     row-level security with no new grant (a worker-app or customer-app display is a later step; the customer app needs a
--     pull request to Shariq's repository). Staff search and read codes through admin_users_list and admin_person_code.

create sequence public.worker_code_seq start 2001;
create sequence public.resident_code_seq start 2001;

alter table public.profiles add column code text;

-- Number the people who already exist, oldest first.
with numbered as (
  select id,
         case role when 'worker' then 'W-' else 'R-' end
           || (2000 + row_number() over (partition by role order by created_at, id)) as new_code
    from public.profiles
   where role in ('worker', 'resident')
)
update public.profiles p set code = n.new_code from numbered n where p.id = n.id;

select setval('public.worker_code_seq',
              2000 + (select count(*) from public.profiles where role = 'worker'), true);
select setval('public.resident_code_seq',
              2000 + (select count(*) from public.profiles where role = 'resident'), true);

alter table public.profiles
  add constraint profiles_code_key unique (code),
  add constraint profiles_code_format check (
    code is null
    or (role = 'worker' and code ~ '^W-[0-9]{4,}$')
    or (role = 'resident' and code ~ '^R-[0-9]{4,}$'));

-- Assigns the code on insert (or when a role first becomes worker or resident) and refuses any later change.
create function private.assign_person_code()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and old.code is not null and new.code is distinct from old.code then
    raise exception 'a person code cannot be changed' using errcode = '42501';
  end if;
  if new.code is null and new.role = 'worker' then
    new.code := 'W-' || nextval('public.worker_code_seq');
  elsif new.code is null and new.role = 'resident' then
    new.code := 'R-' || nextval('public.resident_code_seq');
  end if;
  return new;
end;
$$;

revoke all on function private.assign_person_code() from public, anon, authenticated;

create trigger profiles_assign_person_code
  before insert or update of role, code on public.profiles
  for each row execute function private.assign_person_code();

-- ---------------------------------------------------------------------------------------------------------------
-- Admin: the people list also searches the code and returns it (same signature as 0042).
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
  if p_state is null or p_state not in ('all', 'active', 'suspended', 'open_reports') then
    raise exception 'state must be all, active, suspended or open_reports';
  end if;
  v_like := private.like_pattern(p_search);

  with m as (
    select p.id, p.code, p.full_name, p.phone, p.account_status, p.created_at,
           (select count(*) from public.reports r where r.against_id = p.id and r.status <> 'resolved') as open_reports
      from public.profiles p
     where p.role = p_role and p.verification_status = 'approved'
       and (p_state = 'all' or (p_state = 'active' and p.account_status = 'active')
            or (p_state = 'suspended' and p.account_status = 'suspended')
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
           'open_reports', pg.open_reports,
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

-- One person's code for the profile pages (kept separate so the large detail functions stay untouched).
create function public.admin_person_code(p_profile uuid)
returns text
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  return (select p.code from public.profiles p where p.id = p_profile);
end;
$$;

revoke all on function public.admin_person_code(uuid) from public, anon;
grant execute on function public.admin_person_code(uuid) to authenticated;
