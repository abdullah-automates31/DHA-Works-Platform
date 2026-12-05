import { useLiveRefresh } from '@/features/live/useLiveRefresh';
import { mergeById } from '@/lib/paging';
import { supabase } from '@/lib/supabase';
import { usePaged, type Paged } from '@/lib/usePaged';

import { parseAboutReports, type AboutReport } from './about';

type AboutState = { reports: AboutReport[]; hasMore: boolean; consumed: number };
export type ReportsAboutMeData = Paged<AboutState>;

const PAGE = 20;
const MAX_PAGE = 50; // the database never returns more than 50 rows at once

async function fetchPage(from: number, count: number): Promise<AboutState | null> {
  // my_reports_about_me() returns only complaints about the signed-in worker that staff have opened or closed, newest first (migration 0099).
  const { data, error } = await supabase.rpc('my_reports_about_me', { p_limit: Math.min(count, MAX_PAGE), p_offset: from });
  if (error) return null;
  const page = parseAboutReports(data);
  if (!page) return null;
  return { reports: page.reports, consumed: page.reports.length, hasMore: from + page.reports.length < page.total };
}

export function useReportsAboutMe() {
  const paged = usePaged<AboutState>({
    pageSize: PAGE,
    first: (count) => fetchPage(0, count),
    more: async (current) => {
      const page = await fetchPage(current.consumed, PAGE);
      if (!page) return null;
      return { reports: mergeById(current.reports, page.reports), hasMore: page.hasMore, consumed: current.consumed + page.consumed };
    },
  });
  const { reload } = paged;
  // DHA's notices are written in the same transaction as the status change, so a new notice means a complaint moved.
  useLiveRefresh(() => void reload());
  return paged;
}
