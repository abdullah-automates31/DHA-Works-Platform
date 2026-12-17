'use server';

import { createClient } from '@/lib/supabase/server';
import { type NavCounts, parseNavCounts } from './counts';

/**
 * Fresh sidebar badges, read by the sidebar after a page change, a form submit or when the tab comes back into view.
 * The database refuses anyone who is not a verified admin (public.admin_nav_counts checks is_admin()); then this returns
 * null and the sidebar keeps what it shows. It never redirects, so a refresh racing a sign-out does nothing. This is the one
 * portal action that deliberately does not call requireAdmin() (scripts/admin-routes.test.mjs lists it as the exception).
 */
export async function navCountsAction(): Promise<NavCounts | null> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc('admin_nav_counts');
  return error ? null : parseNavCounts(data);
}
