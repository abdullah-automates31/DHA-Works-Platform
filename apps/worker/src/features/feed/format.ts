// Display helpers for W07 Open jobs (unit tested with node --test). Times are the phone's local time.
import { t } from '../../i18n/index.ts';

const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** "12 min ago", "1 hr ago", "3 hrs ago", "2 days ago" (the design's wording). */
export function timeAgo(iso: string | null | undefined, now: Date = new Date()): string {
  if (!iso) return '';
  const then = new Date(iso).getTime();
  if (Number.isNaN(then)) return '';
  const minutes = Math.max(0, Math.floor((now.getTime() - then) / 60_000));
  if (minutes < 1) return t('feed.justNow');
  if (minutes < 60) return t('feed.minAgo', { n: minutes });
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return hours === 1 ? t('feed.hrAgo') : t('feed.hrsAgo', { n: hours });
  const days = Math.floor(hours / 24);
  return days === 1 ? t('feed.dayAgo') : t('feed.daysAgo', { n: days });
}

/** ["Plumbing"] -> "Plumbing"; two -> "A and B"; three -> "A, B and C". */
export function joinList(items: readonly string[]): string {
  if (items.length <= 1) return items[0] ?? '';
  return t('feed.listAnd', { list: items.slice(0, -1).join(', '), last: items[items.length - 1] ?? '' });
}

/** "Plumbing jobs in Phase 5, 6 and 7" (the design's subtitle, built from the worker's own trades and phases). */
export function feedSubtitle(trades: readonly string[], phases: readonly number[]): string {
  const sorted = [...phases].sort((a, b) => a - b);
  const what = trades.length === 0 ? t('feed.subtitleJobs') : t('feed.subtitleTrades', { trades: joinList(trades) });
  return sorted.length === 0 ? what : t('feed.subtitleWhere', { what, phases: joinList(sorted.map(String)) });
}

function clock(hours: number, minutes: number): { text: string; period: 'AM' | 'PM' } {
  const hour12 = hours % 12 === 0 ? 12 : hours % 12;
  return { text: minutes === 0 ? String(hour12) : `${hour12}:${String(minutes).padStart(2, '0')}`, period: hours < 12 ? 'AM' : 'PM' };
}

function parseTime(value: string | null | undefined): { h: number; m: number } | null {
  const match = /^(\d{1,2}):(\d{2})/.exec(value ?? '');
  if (!match) return null;
  return { h: Number(match[1]), m: Number(match[2]) };
}

/**
 * A Postgres time column ("16:00:00") as the visiting time: "4 PM". Only the START is shown: nobody decides an end time (the stored end
 * is a placeholder, start + 1 hour, migration 0059), so an end is never printed.
 */
export function startTime(from: string | null | undefined): string {
  const a = parseTime(from);
  if (!a) return '';
  const start = clock(a.h, a.m);
  return `${start.text} ${start.period}`;
}

/** "2026-10-24" -> "Sat 24 Oct". */
export function shortDate(isoDate: string | null | undefined): string {
  const match = /^(\d{4})-(\d{2})-(\d{2})/.exec(isoDate ?? '');
  if (!match) return '';
  const date = new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]));
  return `${WEEKDAYS[date.getDay()]} ${date.getDate()} ${MONTHS[date.getMonth()]}`;
}

export type WhenPill = { urgent: boolean; text: string };

/**
 * The time pill on a card. ASAP jobs read "As soon as possible" plus "today" when they were posted today;
 * scheduled jobs read "Sat 24 Oct · 4 PM": the date and the time the resident chose to be visited.
 */
export function whenPill(
  job: { urgency: string; preferredDate: string | null; windowFrom: string | null; windowTo: string | null; postedAt: string | null },
  now: Date = new Date(),
): WhenPill {
  if (job.urgency === 'asap') {
    const posted = job.postedAt ? new Date(job.postedAt) : null;
    const today =
      posted !== null &&
      posted.getFullYear() === now.getFullYear() &&
      posted.getMonth() === now.getMonth() &&
      posted.getDate() === now.getDate();
    return { urgent: true, text: today ? t('feed.asapToday') : t('feed.asap') };
  }
  const parts = [shortDate(job.preferredDate), startTime(job.windowFrom)].filter(Boolean);
  return { urgent: false, text: parts.join(' · ') };
}

/** Category ids are fixed by the catalogue seed (0002); anything else falls back to the generic tool icon. */
export type CategoryIconKey = 'wrench' | 'bolt' | 'snow' | 'hammer' | 'brush' | 'sparkle' | 'flame' | 'tool';
const ICONS_BY_CATEGORY: Record<number, CategoryIconKey> = {
  1: 'wrench', // Plumbing
  2: 'bolt', // Electrical
  3: 'snow', // AC & Refrigeration
  4: 'hammer', // Carpentry
  5: 'brush', // Painting
  6: 'sparkle', // Cleaning
  7: 'flame', // Welding & Ironwork
  8: 'tool', // General Handyman
};
export function categoryIconKey(categoryId: number | null | undefined): CategoryIconKey {
  return (categoryId !== null && categoryId !== undefined ? ICONS_BY_CATEGORY[categoryId] : undefined) ?? 'tool';
}
