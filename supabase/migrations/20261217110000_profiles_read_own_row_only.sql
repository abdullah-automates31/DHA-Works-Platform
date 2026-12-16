-- PROPOSAL 0123 (step 2 of 2, 17 Dec 2026, CNIC audit): profiles rows are readable by their owner only.
-- Risk it closes: a verified admin's session token could read every person's full CNIC, phone, email and date of birth
-- straight from the REST API (GET /rest/v1/profiles?select=cnic), outside the portal, in one request. A stolen admin
-- session lasts up to 2 days. The portal never needs that: every admin screen goes through admin_* functions (security
-- definer, each checks is_admin()) that return only what the screen shows, CNIC masked (90001-*******-1). The last direct
-- read (profile picture paths) moves to admin_avatar_paths in 0122.
-- Not affected: the worker app and the customer app read their OWN row (CNIC included, to pre-fill onboarding) — still
-- allowed. Views run as their owner and functions are security definer, so they are unaffected. The other policies that
-- look into profiles (verification_documents, identity uploads, app_settings) only look at the caller's own row.
-- Apply only after the portal that uses admin_avatar_paths is live.

alter policy profiles_read on public.profiles
  using (id = (select auth.uid()));
