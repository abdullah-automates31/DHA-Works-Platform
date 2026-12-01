// Pure rules for Ratings & Reviews (unit tested with node --test). Reads what my_reviews() returns (migration 0090).
//
// PRIVACY: the database sends stars only, and this parser is a second wall: it copies ONLY the fields listed here, so a comment,
// a customer name or a job reference could never reach the screen even if one were ever added to the answer by mistake.

export type ReviewRow = {
  id: string;
  /** First day of the month the review was written, as YYYY-MM-DD. */
  month: string;
  behaviour: number;
  completeness: number;
  quality: number;
  score: number;
  hireAgain: boolean;
  category: string;
};

export type ReviewSummary = {
  count: number;
  average: number | null;
  behaviour: number | null;
  completeness: number | null;
  quality: number | null;
  hireAgainYes: number;
};

export type MyReviews = { summary: ReviewSummary; rows: ReviewRow[] };

export const PAGE_SIZE = 20;

const EMPTY: MyReviews = { summary: { count: 0, average: null, behaviour: null, completeness: null, quality: null, hireAgainYes: 0 }, rows: [] };

function obj(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? (value as Record<string, unknown>) : null;
}

function num(value: unknown): number | null {
  const n = typeof value === 'string' ? Number(value) : value;
  return typeof n === 'number' && Number.isFinite(n) ? n : null;
}

function star(value: unknown): number | null {
  const n = num(value);
  return n !== null && n >= 1 && n <= 5 ? n : null;
}

const MONTH = /^\d{4}-\d{2}-\d{2}$/;

export function parseMyReviews(json: unknown): MyReviews {
  const o = obj(json);
  if (!o) return EMPTY;
  const s = obj(o.summary);
  const summary: ReviewSummary = {
    count: Math.max(0, Math.trunc(num(s?.count) ?? 0)),
    average: num(s?.average),
    behaviour: num(s?.behaviour),
    completeness: num(s?.completeness),
    quality: num(s?.quality),
    hireAgainYes: Math.max(0, Math.trunc(num(s?.hire_again_yes) ?? 0)),
  };
  const rows: ReviewRow[] = [];
  for (const raw of Array.isArray(o.rows) ? o.rows : []) {
    const r = obj(raw);
    if (!r || typeof r.id !== 'string' || typeof r.month !== 'string' || !MONTH.test(r.month)) continue;
    const behaviour = star(r.behaviour);
    const completeness = star(r.completeness);
    const quality = star(r.quality);
    const score = num(r.score);
    if (behaviour === null || completeness === null || quality === null || score === null) continue;
    rows.push({
      id: r.id,
      month: r.month,
      behaviour,
      completeness,
      quality,
      score,
      hireAgain: r.hire_again === true,
      category: typeof r.category === 'string' ? r.category : '',
    });
  }
  return { summary, rows };
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** "2026-11-01" -> "Nov 2026". Month and year only: never the day. */
export function monthLabel(month: string): string {
  if (!MONTH.test(month)) return '';
  const m = Number(month.slice(5, 7));
  return m >= 1 && m <= 12 ? `${MONTHS[m - 1]} ${month.slice(0, 4)}` : '';
}

/** A star score with one decimal for the big number ("4.3"), or a dash when there is nothing to average yet. */
export function scoreText(value: number | null): string {
  return value === null ? '-' : value.toFixed(1);
}

/** Whole-number percentage of customers who would hire the worker again, or null with no reviews. */
export function hireAgainPercent(s: Pick<ReviewSummary, 'count' | 'hireAgainYes'>): number | null {
  return s.count > 0 ? Math.round((s.hireAgainYes / s.count) * 100) : null;
}

/** True when more pages may exist: the last page was full. */
export function mayHaveMore(lastPageSize: number): boolean {
  return lastPageSize >= PAGE_SIZE;
}
