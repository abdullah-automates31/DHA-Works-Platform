-- 0121: quick search for the admin portal's Ctrl+K palette (owner, 16 Dec 2026).
-- One staff-only call returns at most 5 jobs, 5 workers and 5 residents:
--   jobs:      job code (DW-2870, or part of it such as 2870) or title
--   workers:   name, worker code (W-2001, or 2001) or phone
--   residents: name, resident code (R-2001) or phone
-- Phone numbers match in any of the usual forms: 03323524004, +923323524004 and 923323524004 all become the 10-digit
-- national number 3323524004 on both sides (stored numbers on DEV are +92...). Phone matching needs at least 4 digits.
-- CNIC is never searched or returned (no identity column is read). No address, plot or email is returned.
-- The text is a parameter (no dynamic SQL); LIKE wildcards typed by the admin are escaped. Under 2 characters returns
-- nothing. Read-only; refuses anyone who is not a verified admin (public.is_admin()).

create or replace function private.national_phone(p text)
returns text
language sql immutable set search_path = ''
as $$
  select case
           when d like '92%' and length(d) = 12 then substr(d, 3)
           when d like '0%' and length(d) = 11 then substr(d, 2)
           else d
         end
    from (select regexp_replace(coalesce(p, ''), '\D', '', 'g') as d) x;
$$;
revoke all on function private.national_phone(text) from public, anon, authenticated;

create or replace function public.admin_quick_search(p_q text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_q text := left(btrim(coalesce(p_q, '')), 60);
  v_like text;
  v_digits text;
  v_phone text;
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if length(v_q) < 2 then
    return jsonb_build_object('jobs', '[]'::jsonb, 'workers', '[]'::jsonb, 'residents', '[]'::jsonb);
  end if;
  v_like := '%' || replace(replace(replace(v_q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  v_digits := regexp_replace(v_q, '\D', '', 'g');
  -- phone search only for a query that is a phone number (digits, spaces, dashes and a leading +) of 4 or more digits
  v_phone := case when v_q ~ '^\+?[0-9 \-]+$' and length(v_digits) >= 4 then private.national_phone(v_digits) end;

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
$$;

revoke all on function public.admin_quick_search(text) from public, anon;
grant execute on function public.admin_quick_search(text) to authenticated;
