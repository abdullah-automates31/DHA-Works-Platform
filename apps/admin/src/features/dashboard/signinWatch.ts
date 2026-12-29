// Failed sign-in codes on the dashboard (migration 0128, admin_signin_code_watch). Counts only: never a code, a guess, an email, a phone or an address.
// A wrong reply (or anything unexpected) becomes zeros, so the card can never crash the dashboard or show unchecked data.
type Obj = Record<string, unknown>;
const obj = (v: unknown): Obj => (v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as Obj) : {});
const int = (v: unknown): number => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0);
const date = (v: unknown): string | null => (typeof v === 'string' && !Number.isNaN(Date.parse(v)) ? v : null);

export type CodeEventKind = 'admin_code_wrong' | 'admin_code_locked';
export type CodeEvent = { at: string; kind: CodeEventKind; who: string };
export type SigninWatch = {
  wrong1h: number; locked1h: number; issued1h: number;
  wrong24h: number; locked24h: number; issued24h: number;
  accountsHit24h: number;
  recent: CodeEvent[];
};

export const EMPTY_WATCH: SigninWatch = { wrong1h: 0, locked1h: 0, issued1h: 0, wrong24h: 0, locked24h: 0, issued24h: 0, accountsHit24h: 0, recent: [] };

export function parseSigninWatch(raw: unknown): SigninWatch {
  const o = obj(raw);
  const recent = (Array.isArray(o.recent) ? o.recent : []).flatMap((e): CodeEvent[] => {
    const r = obj(e);
    const at = date(r.at);
    const kind = r.kind === 'admin_code_wrong' || r.kind === 'admin_code_locked' ? r.kind : null;
    const who = typeof r.who === 'string' ? r.who.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, 80) : '';
    return at && kind ? [{ at, kind, who: who || 'Unknown staff member' }] : [];
  }).slice(0, 10);
  return {
    wrong1h: int(o.wrong_1h), locked1h: int(o.locked_1h), issued1h: int(o.issued_1h),
    wrong24h: int(o.wrong_24h), locked24h: int(o.locked_24h), issued24h: int(o.issued_24h),
    accountsHit24h: int(o.accounts_hit_24h), recent,
  };
}

/** quiet: nothing in the last hour. notice: a few wrong codes (usually a typing slip). alert: a lock, five or more wrong codes, or four or more codes asked for in one hour (the limit is five). */
export type WatchLevel = 'quiet' | 'notice' | 'alert';
export function watchLevel(w: SigninWatch): WatchLevel {
  if (w.locked1h > 0 || w.wrong1h >= 5 || w.issued1h >= 4) return 'alert';
  if (w.wrong1h > 0) return 'notice';
  return 'quiet';
}

const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`;

export function watchHeadline(w: SigninWatch): string {
  const level = watchLevel(w);
  if (level === 'quiet') return 'No wrong sign-in codes in the last hour.';
  const parts: string[] = [];
  // With no wrong code, the reason for the warning is the number of codes asked for.
  if (w.wrong1h > 0) parts.push(plural(w.wrong1h, 'wrong sign-in code', 'wrong sign-in codes'));
  else if (w.issued1h >= 4) parts.push(plural(w.issued1h, 'sign-in code sent', 'sign-in codes sent'));
  if (w.locked1h > 0) parts.push(plural(w.locked1h, 'account lock', 'account locks'));
  return `${parts.join(' and ')} in the last hour.`;
}

export function watchHelp(w: SigninWatch): string | null {
  const level = watchLevel(w);
  if (level === 'quiet') return null;
  if (level === 'notice') return 'Usually a mistyped code. Nothing is locked.';
  return 'Someone who knows an admin password may be asking for codes. A lock cannot let anyone in; it only blocks that admin for up to an hour. If this was not you or a colleague, tell the owner.';
}

export function watchSummary(w: SigninWatch): string {
  return `Last 24 hours: ${plural(w.wrong24h, 'wrong code', 'wrong codes')}, ${plural(w.locked24h, 'lock', 'locks')}, ${plural(w.issued24h, 'code sent', 'codes sent')}, ${plural(w.accountsHit24h, 'staff account', 'staff accounts')} affected.`;
}

export const EVENT_TEXT: Record<CodeEventKind, string> = {
  admin_code_wrong: 'wrong code',
  admin_code_locked: 'locked after too many wrong codes',
};
