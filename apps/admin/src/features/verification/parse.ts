// Turns the JSON that the database functions return (migration 0038) into typed values. Everything is checked:
// a reply that does not look right becomes an empty or null result instead of reaching a screen unchecked.
import { isDocType, type DocType } from './rules.ts';

type Obj = Record<string, unknown>;
const obj = (v: unknown): Obj | null => (v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as Obj) : null);
const str = (v: unknown): string | null => (typeof v === 'string' ? v : null);
const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);
const strs = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : []);
const nums = (v: unknown): number[] => (Array.isArray(v) ? v.filter((x): x is number => typeof x === 'number' && Number.isFinite(x)) : []);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === 'string' && UUID.test(v);

export type QueueFlags = { docIssues: number; duplicate: boolean; hqVisitAt: string | null };
export type QueueRow = {
  id: string;
  code: string | null;
  flags: QueueFlags;
  name: string | null;
  phone: string | null;
  email: string | null;
  waitingSince: string;
  documents: string[];
  worker: { categories: string[]; phases: number[]; references: number; hasVoice: boolean } | null;
  address: { phase: number; lane: string; plotNo: string } | null;
};
export type Queue = { total: number; rows: QueueRow[] };

export function parseQueue(json: unknown): Queue {
  const o = obj(json);
  const rows: QueueRow[] = [];
  for (const raw of Array.isArray(o?.rows) ? (o.rows as unknown[]) : []) {
    const r = obj(raw);
    if (!r || !isUuid(r.id)) continue;
    const extra = obj(r.extra);
    const addr = obj(extra?.address);
    rows.push({
      id: r.id,
      code: str(r.code),
      flags: { docIssues: num(obj(r.flags)?.doc_issues) ?? 0, duplicate: obj(r.flags)?.duplicate === true, hqVisitAt: str(obj(r.flags)?.hq_visit_at) },
      name: str(r.full_name),
      phone: str(r.phone),
      email: str(r.email),
      waitingSince: str(r.waiting_since) ?? new Date(0).toISOString(),
      documents: strs(r.documents),
      worker: extra && 'categories' in extra ? { categories: strs(extra.categories), phases: nums(extra.phases), references: num(extra.references) ?? 0, hasVoice: extra.has_voice === true } : null,
      address: addr && num(addr.phase) !== null ? { phase: num(addr.phase) as number, lane: str(addr.lane) ?? '', plotNo: str(addr.plot_no) ?? '' } : null,
    });
  }
  return { total: num(o?.total) ?? 0, rows };
}

export function parseCounts(json: unknown): Record<string, number> {
  const o = obj(json) ?? {};
  const out: Record<string, number> = {};
  for (const [k, v] of Object.entries(o)) if (num(v) !== null) out[k] = num(v) as number;
  return out;
}

export type DetailDoc = { type: DocType; path: string; uploadedAt: string | null };
export type DocCheck = { type: DocType; verdict: string; note: string | null; reviewedAt: string | null; by: string | null; stale: boolean };
export type HqVisit = { scheduledFor: string | null; status: string; note: string | null; outcomeNote: string | null; createdAt: string; createdBy: string | null; recordedAt: string | null; recordedBy: string | null };
export type Duplicate = { id: string; code: string | null; role: string; name: string | null; status: string; accountStatus: string; match: 'cnic' | 'phone' };
export type Detail = {
  id: string;
  /** Changes when anything staff check changes; sent back with the decision (migration 0148). */
  version: string | null;
  role: 'worker' | 'resident';
  code: string | null;
  createdAt: string | null;
  dateOfBirth: string | null;
  accountStatus: string;
  docChecks: DocCheck[];
  docCheckLog: { type: DocType; verdict: string; note: string | null; at: string; by: string | null }[];
  missing: string[];
  submissions: string[];
  notes: { body: string; at: string; by: string | null }[];
  hqVisits: HqVisit[];
  duplicates: Duplicate[];
  name: string | null;
  phone: string | null;
  email: string | null;
  cnicMasked: string | null;
  status: string;
  reason: string | null;
  submittedAt: string | null;
  avatarPath: string | null;
  documents: DetailDoc[];
  history: { decision: string; reason: string | null; decidedAt: string; by: string | null }[];
  worker: { experienceYears: number | null; about: string | null; voicePath: string | null; availableToday: boolean | null; categories: string[]; phases: number[]; references: { name: string; phone: string; address: string | null }[] } | null;
  addresses: { label: string | null; phase: number; lane: string; plotNo: string; floor: string | null }[];
};

export function parseDetail(json: unknown): Detail | null {
  const o = obj(json);
  if (!o || !isUuid(o.id) || (o.role !== 'worker' && o.role !== 'resident')) return null;
  const documents: DetailDoc[] = [];
  for (const raw of Array.isArray(o.documents) ? (o.documents as unknown[]) : []) {
    const d = obj(raw);
    if (d && isDocType(d.type) && typeof d.path === 'string' && d.path.length > 0) documents.push({ type: d.type, path: d.path, uploadedAt: str(d.uploaded_at) });
  }
  const w = obj(o.worker);
  const list = (v: unknown): Obj[] => (Array.isArray(v) ? (v as unknown[]).map(obj).filter((x): x is Obj => x !== null) : []);
  return {
    id: o.id,
    version: str(o.version),
    role: o.role,
    code: str(o.code),
    createdAt: str(o.created_at),
    dateOfBirth: str(o.date_of_birth),
    accountStatus: str(o.account_status) ?? 'active',
    docChecks: list(o.doc_checks).flatMap((c) => (isDocType(c.type) && str(c.verdict) ? [{ type: c.type, verdict: c.verdict as string, note: str(c.note), reviewedAt: str(c.reviewed_at), by: str(c.by), stale: c.stale === true }] : [])),
    docCheckLog: list(o.doc_check_log).flatMap((c) => (isDocType(c.type) && str(c.verdict) && str(c.at) ? [{ type: c.type, verdict: c.verdict as string, note: str(c.note), at: c.at as string, by: str(c.by) }] : [])),
    missing: strs(o.missing),
    submissions: strs(o.submissions),
    notes: list(o.notes).flatMap((n) => (str(n.body) && str(n.at) ? [{ body: n.body as string, at: n.at as string, by: str(n.by) }] : [])),
    hqVisits: list(o.hq_visits).flatMap((h) => (str(h.status) && str(h.created_at) ? [{ scheduledFor: str(h.scheduled_for), status: h.status as string, note: str(h.note), outcomeNote: str(h.outcome_note), createdAt: h.created_at as string, createdBy: str(h.created_by), recordedAt: str(h.recorded_at), recordedBy: str(h.recorded_by) }] : [])),
    duplicates: list(o.duplicates).flatMap((x) => (isUuid(x.id) ? [{ id: x.id, code: str(x.code), role: str(x.role) ?? '', name: str(x.full_name), status: str(x.status) ?? '', accountStatus: str(x.account_status) ?? '', match: x.match === 'cnic' ? ('cnic' as const) : ('phone' as const) }] : [])),
    name: str(o.full_name),
    phone: str(o.phone),
    email: str(o.email),
    cnicMasked: str(o.cnic_masked),
    status: str(o.status) ?? 'pending',
    reason: str(o.reason),
    submittedAt: str(o.submitted_at),
    avatarPath: str(o.avatar_path),
    documents,
    history: (Array.isArray(o.history) ? (o.history as unknown[]) : []).flatMap((raw) => {
      const h = obj(raw);
      return h && str(h.decision) && str(h.decided_at) ? [{ decision: h.decision as string, reason: str(h.reason), decidedAt: h.decided_at as string, by: str(h.decided_by_name) }] : [];
    }),
    worker: o.role === 'worker' ? {
      experienceYears: num(w?.experience_years),
      about: str(w?.about),
      voicePath: str(w?.voice_intro_path),
      availableToday: typeof w?.available_today === 'boolean' ? w.available_today : null,
      categories: strs(o.categories),
      phases: nums(o.phases),
      references: (Array.isArray(o.references) ? (o.references as unknown[]) : []).flatMap((raw) => {
        const r = obj(raw);
        return r && str(r.name) && str(r.phone) ? [{ name: r.name as string, phone: r.phone as string, address: str(r.address) }] : [];
      }),
    } : null,
    addresses: (Array.isArray(o.addresses) ? (o.addresses as unknown[]) : []).flatMap((raw) => {
      const a = obj(raw);
      return a && num(a.phase) !== null ? [{ label: str(a.label), phase: num(a.phase) as number, lane: str(a.lane) ?? '', plotNo: str(a.plot_no) ?? '', floor: str(a.floor) }] : [];
    }),
  };
}

/** A storage path is only ever used if it is a plain "<uuid>/<file>" path: no traversal, no absolute path. */
export function safeStoragePath(path: string): boolean {
  return /^[0-9a-f-]{36}\/[A-Za-z0-9._-]{1,200}$/i.test(path) && !path.includes('..');
}
