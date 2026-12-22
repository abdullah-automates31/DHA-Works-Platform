// The two filters of the Jobs list that other pages link to (migration 0135): the jobs of one person, and the jobs posted in a
// dashboard period. Pure and unit tested.
import { isUuid, obj, str } from '../../lib/json.ts';
import { buildHref } from '../../lib/format.ts';
import { parseCustomRange, RANGES, type Range } from '../dashboard/rules.ts';

/** ?person=: nothing, a person's ID, or text that cannot be an ID (then the list stays empty: never "all jobs" under a person's link). */
export type PersonFilter = { kind: 'none' } | { kind: 'invalid' } | { kind: 'id'; id: string };

export function parsePerson(v: unknown): PersonFilter {
  if (v === undefined || v === null || v === '') return { kind: 'none' };
  return isUuid(v) ? { kind: 'id', id: v } : { kind: 'invalid' };
}

/** The name the database gives back for that ID; null when there is no such worker or resident. */
export function parsePersonName(json: unknown): string | null {
  const p = obj(obj(json)?.person);
  return p ? (str(p.name) ?? 'this person') : null;
}

/** What the chip says. `failed`: the list did not load, so nothing is known about the person. */
export function personLabel(person: PersonFilter, name: string | null, failed = false): string | null {
  if (person.kind === 'none') return null;
  if (person.kind === 'id' && name) return `Jobs of ${name}`;
  return person.kind === 'id' && failed ? 'Jobs of one person' : 'Person not found';
}

export type PostedFilter = { key: string; label: string };

/** ?posted=: a dashboard period (30d, prev_month, custom:2026-12-01:2026-12-05). Anything else is no filter. */
export function parsePosted(v: unknown): PostedFilter | null {
  if (typeof v !== 'string') return null;
  const preset = RANGES.find((r) => r.key === v);
  if (preset) return { key: preset.key, label: `Posted ${preset.title}` };
  const parts = v.split(':');
  if (parts.length !== 3 || parts[0] !== 'custom') return null;
  const custom = parseCustomRange(parts[1], parts[2]);
  return custom.ok ? { key: custom.rpc, label: `Posted ${custom.title}` } : null;
}

/** Where the dashboard card "Jobs posted" goes: exactly the jobs it counts. */
export function postedHref(range: Range, custom: { rpc: string } | null): string {
  if (custom) return buildHref('/jobs', { posted: custom.rpc });
  return range === 'today' ? '/jobs?today=1' : buildHref('/jobs', { posted: range });
}

export function personHref(id: string): string {
  return buildHref('/jobs', { person: id });
}
