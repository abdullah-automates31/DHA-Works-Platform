// The arrival time a worker proposes on the customer's day (owner flow 29 Nov, migration 0085). Pure helpers, unit tested.
// The customer chooses only the DAY; the worker picks a time on that day, the customer may ask for another time, and the
// worker answers. There is no end time: nobody decides how long a job takes. Times are Karachi time (Pakistan has no
// daylight saving), so the ISO string carries +05:00 and does not depend on the phone's own time zone.
import { clockLabel } from './visit.ts';

export const FIRST_HOUR = 0; // mirrors app_settings visit_first_hour (0 = from midnight, migration 0091); the database refuses anything outside it
export const LAST_HOUR = 23; // mirrors visit_last_hour: the whole of this hour counts, so 23 = up to 23:59
export const STEP_MINUTES = 30;
export const LEAD_MINUTES = 35; // the database needs at least 30 minutes from now; a little spare so the tap does not race it

export type ArrivalSlot = { time: string; label: string; iso: string };

const two = (n: number) => String(n).padStart(2, '0');

/** "2026-11-30" + "15:30" -> "2026-11-30T15:30:00+05:00". Null when the day is not a plain date. */
export function slotIso(date: string, time: string): string | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^\d{2}:\d{2}$/.test(time)) return null;
  return `${date}T${time}:00+05:00`;
}

export type SlotRange = { from?: string | null; to?: string | null }; // a customer's window: only times inside it (inclusive)

/** Half-hour arrival times on `date`, any hour of the day (migration 0091), minus any that are too soon or outside a window. */
export function arrivalSlots(date: string | null, now: Date, range: SlotRange = {}): ArrivalSlot[] {
  if (!date) return [];
  const earliest = now.getTime() + LEAD_MINUTES * 60_000;
  const from = range.from ? new Date(range.from).getTime() : null;
  const to = range.to ? new Date(range.to).getTime() : null;
  const slots: ArrivalSlot[] = [];
  for (let minutes = FIRST_HOUR * 60; minutes < (LAST_HOUR + 1) * 60; minutes += STEP_MINUTES) {
    const time = `${two(Math.floor(minutes / 60))}:${two(minutes % 60)}`;
    const iso = slotIso(date, time);
    if (!iso) return [];
    const at = new Date(iso).getTime();
    if (at < earliest) continue;
    if (from !== null && at < from) continue;
    if (to !== null && at > to) continue;
    slots.push({ time, label: clockLabel(time), iso });
  }
  return slots;
}

/** "3 PM", read in Karachi time whatever the phone's zone is. */
export function karachiClock(iso: string | null | undefined): string {
  if (!iso) return '';
  const at = new Date(iso);
  if (Number.isNaN(at.getTime())) return '';
  const local = new Date(at.getTime() + 5 * 3_600_000); // shift so the UTC getters read Karachi wall time
  return clockLabel(`${two(local.getUTCHours())}:${two(local.getUTCMinutes())}`);
}

/** "15:30" in Karachi time, for the busy-estimate maths that takes a date and a start time. */
export function karachiHm(iso: string | null | undefined): string | null {
  if (!iso) return null;
  const at = new Date(iso);
  if (Number.isNaN(at.getTime())) return null;
  const local = new Date(at.getTime() + 5 * 3_600_000);
  return `${two(local.getUTCHours())}:${two(local.getUTCMinutes())}`;
}

/** "2026-11-30": the Karachi calendar day of a moment. */
export function karachiDate(iso: string | null | undefined): string | null {
  if (!iso) return null;
  const at = new Date(iso);
  if (Number.isNaN(at.getTime())) return null;
  return new Date(at.getTime() + 5 * 3_600_000).toISOString().slice(0, 10);
}

// ---- A time typed by hand (any minute, not only the half-hour chips)
export type CustomTimeInput = { hour: string; minute: string; pm: boolean };
export type CustomProblem = 'incomplete' | 'invalid' | 'hours' | 'soon' | 'range';
export type CustomResult = { ok: true; slot: ArrivalSlot } | { ok: false; problem: CustomProblem };

/** "3", "10", PM on `date` as an arrival time. Mirrors the database: any hour of the day, at least 30 minutes ahead, inside a window when there is one. */
export function customSlot(date: string | null, input: CustomTimeInput, now: Date, range: SlotRange = {}): CustomResult {
  if (!date || input.hour.trim() === '' || input.minute.trim() === '') return { ok: false, problem: 'incomplete' };
  if (!/^\d{1,2}$/.test(input.hour.trim()) || !/^\d{1,2}$/.test(input.minute.trim())) return { ok: false, problem: 'invalid' };
  const hour12 = Number(input.hour);
  const minute = Number(input.minute);
  if (hour12 < 1 || hour12 > 12 || minute > 59) return { ok: false, problem: 'invalid' };
  const hour = (hour12 % 12) + (input.pm ? 12 : 0);
  const minutes = hour * 60 + minute;
  if (minutes < FIRST_HOUR * 60 || minutes >= (LAST_HOUR + 1) * 60) return { ok: false, problem: 'hours' };
  const time = `${two(hour)}:${two(minute)}`;
  const iso = slotIso(date, time);
  if (!iso) return { ok: false, problem: 'invalid' };
  const at = new Date(iso).getTime();
  if (at < now.getTime() + LEAD_MINUTES * 60_000) return { ok: false, problem: 'soon' };
  if ((range.from && at < new Date(range.from).getTime()) || (range.to && at > new Date(range.to).getTime())) return { ok: false, problem: 'range' };
  return { ok: true, slot: { time, label: clockLabel(time), iso } };
}

// ---- Only a few quick choices; anything else goes through "Other time"
const PRESET_TIMES = ['09:00', '11:00', '14:00', '16:00', '18:00'];
export const QUICK_COUNT = 5;

/**
 * Five quick times out of the ones that can still be picked: the usual 9 AM, 11 AM, 2 PM, 4 PM and 6 PM when at least three of
 * them are still possible, otherwise five spread evenly over what is left (late in the day, or inside a customer window).
 */
export function quickSlots(slots: ArrivalSlot[], count: number = QUICK_COUNT): ArrivalSlot[] {
  if (slots.length <= count) return slots;
  const presets = slots.filter((s) => PRESET_TIMES.includes(s.time));
  if (presets.length >= 3) return presets;
  const picked: ArrivalSlot[] = [];
  for (let i = 0; i < count; i++) {
    const slot = slots[Math.round((i * (slots.length - 1)) / (count - 1))];
    if (slot && !picked.includes(slot)) picked.push(slot);
  }
  return picked;
}
