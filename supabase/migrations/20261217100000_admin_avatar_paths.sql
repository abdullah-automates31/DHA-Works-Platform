-- PROPOSAL 0122 (step 1 of 2, 17 Dec 2026, CNIC audit): profile picture paths for the portal through a staff-only function.
-- Today the portal reads other people's profiles rows directly (lib/avatars.ts: select id, avatar_path), which works only
-- because the profiles read policy lets a verified admin read EVERY row with EVERY column, CNIC included. This function
-- returns just the picture paths, so step 2 (0123) can take away the admins' direct row access without breaking pictures.
-- Deploy order: this migration, then the portal that calls it, then 0123.

create or replace function public.admin_avatar_paths(p_ids uuid[])
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'not available' using errcode = '42501';
  end if;
  if coalesce(cardinality(p_ids), 0) > 200 then
    raise exception 'too many people at once' using errcode = '22023';
  end if;
  return (select coalesce(jsonb_object_agg(p.id, p.avatar_path), '{}'::jsonb)
            from public.profiles p
           where p.id = any (coalesce(p_ids, '{}'::uuid[])) and p.avatar_path is not null);
end;
$$;

revoke all on function public.admin_avatar_paths(uuid[]) from public, anon;
grant execute on function public.admin_avatar_paths(uuid[]) to authenticated;
