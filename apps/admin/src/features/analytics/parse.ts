// Safe readers for the JSON from admin_analytics / admin_analytics_monthly (migration 0111). A missing or odd value becomes
// null or an empty list, so a page can never crash on an unexpected reply.
export type J = Record<string, unknown>;

export const obj = (v: unknown): J => (v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as J) : {});
export const list = (v: unknown): J[] => (Array.isArray(v) ? v.map(obj) : []);

/** A number at a path (numbers may arrive as JSON numbers or numeric strings); null when missing. */
export function num(o: unknown, ...path: string[]): number | null {
  let cur: unknown = o;
  for (const k of path) cur = obj(cur)[k];
  if (typeof cur === 'number' && Number.isFinite(cur)) return cur;
  if (typeof cur === 'string' && cur.trim() !== '' && Number.isFinite(Number(cur))) return Number(cur);
  return null;
}

/** Like num but 0 when missing (counts). */
export const count = (o: unknown, ...path: string[]): number => num(o, ...path) ?? 0;

export function str(o: unknown, ...path: string[]): string | null {
  let cur: unknown = o;
  for (const k of path) cur = obj(cur)[k];
  return typeof cur === 'string' && cur.length > 0 ? cur : null;
}

export type Series = ({ b: string } & Record<string, number | string | null>)[];

/** The series rows: each bucket keeps its day key and its numeric fields only. */
export function series(v: unknown): Series {
  return list(v)
    .filter((r) => typeof r.b === 'string')
    .map((r) => {
      const out: { b: string } & Record<string, number | string | null> = { b: r.b as string };
      for (const k of Object.keys(r)) if (k !== 'b') out[k] = num(r, k);
      return out;
    });
}
