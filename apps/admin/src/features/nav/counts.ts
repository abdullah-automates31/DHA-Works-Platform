// Sidebar badges (owner, 16 Dec): one call, public.admin_nav_counts() (migration 0120), each number counted like its page.

export type NavCounts = {
  name: string | null;
  workers: number;
  residents: number;
  cancellations: number;
  reports: number;
  /** open "I feel unsafe" reports: the Reports badge is red only when this is above 0 */
  unsafeOpen: number;
  requests: number;
  /** payments waiting for staff to check */
  dues: number;
};

export const EMPTY_COUNTS: NavCounts = { name: null, workers: 0, residents: 0, cancellations: 0, reports: 0, unsafeOpen: 0, requests: 0, dues: 0 };

const count = (v: unknown): number => {
  const n = typeof v === 'number' ? v : typeof v === 'string' ? Number(v) : NaN;
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : 0;
};

export function parseNavCounts(data: unknown): NavCounts {
  if (!data || typeof data !== 'object' || Array.isArray(data)) return EMPTY_COUNTS;
  const d = data as Record<string, unknown>;
  return {
    name: typeof d.name === 'string' && d.name.trim() ? d.name : null,
    workers: count(d.workers),
    residents: count(d.residents),
    cancellations: count(d.cancellations),
    reports: count(d.reports),
    unsafeOpen: count(d.unsafe_open),
    requests: count(d.requests),
    dues: count(d.dues),
  };
}

/** Hidden at 0, the number up to 99, then "99+". */
export function badgeText(n: number | undefined): string | null {
  if (!n || n <= 0) return null;
  return n > 99 ? '99+' : String(n);
}
