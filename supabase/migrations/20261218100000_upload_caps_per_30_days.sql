-- 0124 (18 Dec 2026): upload limits count the last 30 days, not every file ever uploaded.
--
-- Found in the worker-app audit of 18 Dec. Since 0032 (and 0073 for payment screenshots) each user has a file limit per bucket,
-- but the count was over ALL files the user ever uploaded, and some of those files can never be deleted:
--   * dues-proof (payment screenshots): limit 60, no delete rule at all. A screenshot is required for every dues payment, and a
--     rejected payment still keeps its file. A worker who pays weekly reaches 60 in about a year and can then never pay dues in
--     the app again, so the dues pile up and the worker ends up suspended.
--   * job-media: limit 600. A material bill that is filed on a quote can never be deleted (0030), so after 600 bills a worker
--     can no longer complete a job with materials.
--   * worker-media 100, report-media 100, identity 30: the same problem, slower.
--   * An upload whose save then fails (network) leaves its file behind, and it counted for ever as well.
--
-- Now the same numbers apply per rolling 30 days (files whose created_at is within the last 30 days). The limits still stop
-- anyone from filling the storage quickly; an old file simply stops counting. Who may upload, and where, is unchanged: only the
-- count changes. The resident avatar rule (0084, at most 20 files, the customer app deletes the photo it replaces) is not touched.

create or replace function public.can_upload_media(p_bucket text)
returns boolean
language sql stable security definer set search_path = ''
as $$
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
          where o.bucket_id = p_bucket and o.name like (select auth.uid())::text || '/%'
            and o.created_at > now() - interval '30 days')
         < case p_bucket when 'job-media' then 600 when 'worker-media' then 100 when 'report-media' then 100 when 'identity' then 30 else 0 end;
$$;
revoke execute on function public.can_upload_media(text) from public, anon;
grant execute on function public.can_upload_media(text) to authenticated;

create or replace function public.can_upload_dues_proof()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'worker')
     and (select count(*) from storage.objects o
           where o.bucket_id = 'dues-proof' and o.name like (select auth.uid())::text || '/%'
             and o.created_at > now() - interval '30 days') < 60;
$$;
revoke execute on function public.can_upload_dues_proof() from public, anon;
grant execute on function public.can_upload_dues_proof() to authenticated;
