// Analytics (docs/ANALYTICS.md): sections, periods, number formatting and the CSV file. Pure functions, unit-tested.
// The database decides every number; this file only chooses what to ask for and how to print it.

export const SECTIONS = [
  { key: 'overview', label: 'Overview' },
  { key: 'jobs', label: 'Jobs' },
  { key: 'money', label: 'Money' },
  { key: 'quality', label: 'Quality' },
  { key: 'workers', label: 'Workers' },
  { key: 'residents', label: 'Residents' },
  { key: 'staff', label: 'Staff workload' },
] as const;
export type Section = (typeof SECTIONS)[number]['key'];

export const RANGES = [
  { key: '7d', label: '7 days' },
  { key: '30d', label: '30 days' },
  { key: '90d', label: '90 days' },
  { key: 'this_month', label: 'This month' },
  { key: 'prev_month', label: 'Last month' },
  { key: '6m', label: '6 months' },
  { key: '12m', label: '12 months' },
  { key: '24m', label: '24 months' },
] as const;
export type RangeKey = (typeof RANGES)[number]['key'];

export function parseSection(v: unknown): Section {
  return SECTIONS.find((s) => s.key === v)?.key ?? 'overview';
}

export function parseRange(v: unknown): RangeKey {
  return RANGES.find((r) => r.key === v)?.key ?? '30d';
}

const DAY = /^\d{4}-\d{2}-\d{2}$/;

/** A custom period: two real dates, from 2020, start not after end, at most 731 days (the database checks the same). */
export function parseCustom(from: unknown, to: unknown): { ok: true; rpc: string; from: string; to: string } | { ok: false; hint: string } {
  if (typeof from !== 'string' || typeof to !== 'string' || !DAY.test(from) || !DAY.test(to)) return { ok: false, hint: 'Choose two dates.' };
  const f = Date.parse(`${from}T00:00:00Z`);
  const t = Date.parse(`${to}T00:00:00Z`);
  if (Number.isNaN(f) || Number.isNaN(t) || new Date(f).toISOString().slice(0, 10) !== from || new Date(t).toISOString().slice(0, 10) !== to) {
    return { ok: false, hint: 'One of the dates does not exist.' };
  }
  if (from < '2020-01-01') return { ok: false, hint: 'Dates start in 2020.' };
  if (f > t) return { ok: false, hint: 'The first date is after the second.' };
  if ((t - f) / 86_400_000 + 1 > 731) return { ok: false, hint: 'At most two years.' };
  return { ok: true, rpc: `custom:${from}:${to}`, from, to };
}

/** A month for the printable report: 'YYYY-MM' from January 2020 to this month; anything else becomes last month. */
export function parseMonth(v: unknown, now: Date = new Date()): string {
  const current = karachiMonth(now);
  if (typeof v === 'string' && /^\d{4}-(0[1-9]|1[0-2])$/.test(v) && v >= '2020-01' && v <= current) return v;
  return shiftMonth(current, -1);
}

export function karachiMonth(now: Date): string {
  return new Date(now.getTime() + 5 * 3_600_000).toISOString().slice(0, 7);
}

export function shiftMonth(month: string, by: number): string {
  const [y = 2020, m = 1] = month.split('-').map(Number);
  const d = new Date(Date.UTC(y, m - 1 + by, 1));
  return d.toISOString().slice(0, 7);
}

export function monthTitle(month: string): string {
  const [y = 2020, m = 1] = month.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, 1)).toLocaleDateString('en-GB', { month: 'long', year: 'numeric', timeZone: 'UTC' });
}

/** The change against the previous period. "new" when there was nothing before; never infinity. */
export function change(cur: number | null, prev: number | null): { text: string; dir: 'up' | 'down' | 'flat' | 'none' } {
  if (cur === null || prev === null) return { text: '', dir: 'none' };
  if (cur === prev) return { text: 'No change', dir: 'flat' };
  const diff = cur - prev;
  const sign = diff > 0 ? '+' : '−';
  if (prev === 0) return { text: `${sign}${fmtNum(Math.abs(diff))}, new`, dir: diff > 0 ? 'up' : 'down' };
  const pct = Math.round((Math.abs(diff) / Math.abs(prev)) * 100);
  return { text: `${sign}${fmtNum(Math.abs(diff))} (${sign}${pct}%)`, dir: diff > 0 ? 'up' : 'down' };
}

export function fmtNum(n: number): string {
  return Math.round(n).toLocaleString('en-US');
}

export function pct(part: number, whole: number): string {
  if (!whole) return '–';
  return `${Math.round((part / whole) * 1000) / 10}%`;
}

/** Seconds as a short duration: 45 min, 3.5 h, 2.1 days. null = fewer than 5 values. */
export function duration(seconds: number | null): string {
  if (seconds === null || !Number.isFinite(seconds)) return 'Too few to measure';
  if (seconds < 3600) return `${Math.max(1, Math.round(seconds / 60))} min`;
  if (seconds < 48 * 3600) return `${Math.round((seconds / 3600) * 10) / 10} h`;
  return `${Math.round((seconds / 86400) * 10) / 10} days`;
}

/** Label of one bucket of a series ("3 Mar", "Week of 1 Mar", "Mar 2021"). */
export function bucketLabel(day: string, grain: string): string {
  const d = new Date(`${day}T00:00:00Z`);
  if (Number.isNaN(d.getTime())) return day;
  if (grain === 'month') return d.toLocaleDateString('en-GB', { month: 'short', year: 'numeric', timeZone: 'UTC' });
  const short = d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' });
  return grain === 'week' ? `Week of ${short}` : short;
}

export function periodText(dayFrom: string | null, dayTo: string | null): string {
  if (!dayFrom || !dayTo) return '';
  const f = (s: string) => new Date(`${s}T00:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' });
  return dayFrom === dayTo ? f(dayFrom) : `${f(dayFrom)} to ${f(dayTo)}`;
}

/** The DEV project holds seeded and test data (owner, 8 Dec 2026): every analytics page says so. */
const DEV_REF = 'xiozwoocisesgmegewww';
export function isDevData(supabaseUrl: string | undefined): boolean {
  return typeof supabaseUrl === 'string' && supabaseUrl.includes(DEV_REF);
}

// CSV ------------------------------------------------------------------------------------------------------------------
export const EXPORTS = [
  { key: 'jobs', label: 'Jobs', note: 'by date posted' },
  { key: 'workers', label: 'Workers', note: 'by date registered' },
  { key: 'residents', label: 'Residents', note: 'by date registered' },
  { key: 'dues', label: 'Worker dues', note: 'by date accrued' },
  { key: 'payments', label: 'Payments', note: 'by date sent' },
  { key: 'audit', label: 'Audit log', note: 'by time' },
] as const;
export type ExportKind = (typeof EXPORTS)[number]['key'];
export const EXPORT_RANGES = [...RANGES.map((r) => r.key), 'all'] as const;

export function parseExportKind(v: unknown): ExportKind | null {
  return EXPORTS.find((e) => e.key === v)?.key ?? null;
}

export function parseExportRange(v: unknown): string | null {
  if (typeof v !== 'string') return null;
  if ((EXPORT_RANGES as readonly string[]).includes(v)) return v;
  const m = /^custom:(\d{4}-\d{2}-\d{2}):(\d{4}-\d{2}-\d{2})$/.exec(v);
  if (m) {
    const c = parseCustom(m[1], m[2]);
    return c.ok ? c.rpc : null;
  }
  return null;
}

/** A spreadsheet must never run a cell as a formula: a leading = + - @ tab or carriage return gets a ' in front. */
export function csvCell(v: unknown): string {
  if (v === null || v === undefined) return '';
  let s = typeof v === 'object' ? JSON.stringify(v) : String(v);
  if (/^[=+\-@\t\r]/.test(s)) s = `'${s}`;
  return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

/** UTF-8 with a byte-order mark (Excel then shows Urdu names), CRLF line ends, the columns of the first row. */
/** Rows to CSV. The columns come in the order the database names them; any key it did not name is never written. */
export function toCsv(rows: Record<string, unknown>[], columns?: string[]): string {
  const first = rows[0];
  const cols = columns && columns.length ? columns : first ? Object.keys(first) : [];
  const lines = [cols.map(csvCell).join(','), ...rows.map((r) => cols.map((c) => csvCell(r[c])).join(','))];
  return `﻿${lines.join('\r\n')}\r\n`;
}

export function csvFileName(kind: string, dayFrom: string | null, dayTo: string | null, truncated: boolean): string {
  const span = dayFrom && dayTo ? `${dayFrom}_to_${dayTo}` : 'export';
  return `dha-works-${kind}-${span}${truncated ? '-first-10000' : ''}.csv`.replace(/[^a-z0-9._-]/gi, '-');
}

/** A whole-number axis step of 1, 2 or 5 x 10^n with at most 5 intervals, and the top tick (at least 4). */
/** One chart value: a finite number, else 0 (a missing bucket value is nothing, never NaN). */
export function chartValue(v: unknown): number {
  return typeof v === 'number' && Number.isFinite(v) ? v : 0;
}

/** Total of each series over the whole period: the sum of its buckets, the number the chart legend shows. */
export function seriesTotals(rows: Record<string, unknown>[], keys: string[]): Record<string, number> {
  const out: Record<string, number> = {};
  for (const k of keys) out[k] = rows.reduce((sum, r) => sum + chartValue(r[k]), 0);
  return out;
}

export function niceAxis(v: number): { top: number; step: number } {
  if (v <= 4) return { top: 4, step: 1 };
  const raw = v / 5;
  const p = 10 ** Math.floor(Math.log10(raw));
  const n = raw / p;
  const step = Math.max(1, (n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10) * p);
  return { top: Math.ceil(v / step) * step, step };
}
