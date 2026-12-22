// Ctrl+K / Cmd+K quick search (owner, 16 Dec). The database does the search (admin_quick_search, migration 0121: staff only,
// at most 5 per group, never CNIC); this file holds the pure rules the palette uses.
import { queryFrom } from './rules.ts';

export const DEBOUNCE_MS = 250;
export const QUICK_MIN = 2;

export type QuickJob = { kind: 'job'; id: string; code: string; title: string; status: string; phase: number | null };
export type QuickPerson = { kind: 'worker' | 'resident'; id: string; code: string | null; name: string; phone: string | null; verification: string; account: string };
export type QuickItem = QuickJob | QuickPerson;
export type QuickResults = { jobs: QuickJob[]; workers: QuickPerson[]; residents: QuickPerson[] };

export const NO_RESULTS: QuickResults = { jobs: [], workers: [], residents: [] };

const str = (v: unknown) => (typeof v === 'string' ? v : '');
const list = (v: unknown) => (Array.isArray(v) ? v.slice(0, 5) : []);
const isObj = (v: unknown): v is Record<string, unknown> => !!v && typeof v === 'object' && !Array.isArray(v);

function person(kind: 'worker' | 'resident', v: unknown): QuickPerson | null {
  if (!isObj(v) || !str(v.id)) return null;
  return { kind, id: str(v.id), code: str(v.code) || null, name: str(v.name) || (kind === 'worker' ? 'Worker' : 'Resident'), phone: str(v.phone) || null, verification: str(v.verification), account: str(v.account) };
}

export function parseQuick(data: unknown): QuickResults {
  if (!isObj(data)) return NO_RESULTS;
  const jobs = list(data.jobs)
    .filter(isObj)
    .filter((j) => str(j.id) && str(j.code))
    .map((j): QuickJob => ({ kind: 'job', id: str(j.id), code: str(j.code), title: str(j.title), status: str(j.status), phase: typeof j.phase === 'number' ? j.phase : null }));
  const workers = list(data.workers).map((v) => person('worker', v)).filter((p): p is QuickPerson => p !== null);
  const residents = list(data.residents).map((v) => person('resident', v)).filter((p): p is QuickPerson => p !== null);
  return { jobs, workers, residents };
}

/** The order the arrow keys walk: jobs, then workers, then residents (the order the groups are shown). */
export function flatten(r: QuickResults): QuickItem[] {
  return [...r.jobs, ...r.workers, ...r.residents];
}

/** An approved person has a user page; an applicant has a review page; someone who has not sent an application yet has neither. */
export function hrefFor(item: QuickItem): string {
  const id = encodeURIComponent(item.id);
  if (item.kind === 'job') return `/jobs/${id}`;
  if (item.verification === 'approved' || item.verification === '') return `/users/${id}`;
  if (item.verification === 'incomplete') return `/search?q=${encodeURIComponent(item.code ?? item.name)}`;
  return `/${item.kind}s/${id}`;
}

/** Arrow keys wrap around; with no results the index stays -1. */
export function moveActive(current: number, count: number, step: 1 | -1): number {
  if (count <= 0) return -1;
  if (current < 0) return step === 1 ? 0 : count - 1;
  return (current + step + count) % count;
}

/** What the palette sends: the same cleaning as the search page, at most 60 characters (the database cuts there too). */
export function quickQuery(raw: string): string {
  return queryFrom(raw).slice(0, 60);
}

/**
 * Runs one search at a time and keeps only the newest answer. Asking again for the text that is already being searched joins
 * that search instead of starting over: Enter searches at once, and the 250 ms timer that fires a moment later for the same
 * text used to cancel it, so nothing opened. An answer that is no longer wanted (newer text, or closed) comes back as null.
 */
export function newestSearch<T>(search: (q: string) => Promise<T>) {
  let running: { q: string; answer: Promise<T | null> } | null = null;
  return {
    run(q: string): Promise<T | null> {
      if (running?.q === q) return running.answer;
      const mine: { q: string; answer: Promise<T | null> } = { q, answer: Promise.resolve(null) };
      running = mine;
      mine.answer = (async () => {
        try {
          const found = await search(q);
          return running === mine ? found : null;
        } catch (e) {
          if (running === mine) throw e;
          return null;
        } finally {
          if (running === mine) running = null;
        }
      })();
      return mine.answer;
    },
    cancel() {
      running = null;
    },
  };
}

export function isShortcut(e: { key: string; ctrlKey: boolean; metaKey: boolean; altKey: boolean; shiftKey: boolean }): boolean {
  return (e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey && e.key.toLowerCase() === 'k';
}

/** "03323524004" shown as stored (+92...) reads better in the local form. */
export function localPhone(phone: string | null): string | null {
  if (!phone) return null;
  const d = phone.replace(/\D/g, '');
  if (d.startsWith('92') && d.length === 12) return `0${d.slice(2, 5)} ${d.slice(5)}`;
  return phone;
}
