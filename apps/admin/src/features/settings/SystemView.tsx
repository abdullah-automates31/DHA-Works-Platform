import { cache, Suspense, type ReactNode } from 'react';
import Link from 'next/link';
import { LoadError } from '@/components/ListBits';
import { Chip } from '@/components/ui';
import { requireAdmin } from '@/lib/auth';
import { ago } from '@/lib/format';
import { parseClientErrors, parseSystemStatus } from './parse';
import { cronSignal, formatBytes, pushSignal } from './rules';

type Tone = 'ok' | 'wait' | 'red' | 'gray';
type Row = { label: string; tone: Tone; state: string; detail?: ReactNode };

const BASE = process.env.NEXT_PUBLIC_SUPABASE_URL ?? '';

/** A reachability check: any HTTP answer below 500 means the service is up. Nothing from the answer is shown. */
async function reach(url: string, init: RequestInit): Promise<{ ok: boolean; ms: number; code: number | null }> {
  const t = Date.now();
  try {
    const res = await fetch(url, { ...init, cache: 'no-store', signal: AbortSignal.timeout(4000) });
    return { ok: res.status < 500, ms: Date.now() - t, code: res.status };
  } catch {
    return { ok: false, ms: Date.now() - t, code: null };
  }
}

/** Runs a call and says how long it took. */
async function timed<T>(work: PromiseLike<T>): Promise<{ value: T; ms: number }> {
  const t = Date.now();
  const value = await work;
  return { value, ms: Date.now() - t };
}

/** The database's own answer, asked once per page view and shared by every part below that needs it. */
const loadStatus = cache(async () => {
  const { supabase } = await requireAdmin();
  const { value, ms } = await timed(supabase.rpc('admin_system_status'));
  return { status: parseSystemStatus(value.error ? null : value.data), ms };
});

function StatusRow({ label, tone, state, detail }: Row) {
  return (
    <div className="srow">
      <div className="fx"><div className="xb">{label}</div>{detail ? <div className="mut" style={{ fontSize: 12.5 }}>{detail}</div> : null}</div>
      <div className="st"><Chip tone={tone}>{state}</Chip></div>
    </div>
  );
}

/** One check that fills in when its own answer arrives. An Edge Function that was idle needs 2 to 3 seconds to wake up; it must not hold up the page. */
async function CheckRow({ label, check }: { label: string; check: () => Promise<Omit<Row, 'label'> | null> }) {
  const r = await check();
  return r ? <StatusRow label={label} {...r} /> : null;
}

function Live({ label, check }: { label: string; check: () => Promise<Omit<Row, 'label'> | null> }) {
  return (
    <Suspense fallback={<StatusRow label={label} tone="gray" state="Checking..." />}>
      <CheckRow label={label} check={check} />
    </Suspense>
  );
}

async function checkDatabase(): Promise<Omit<Row, 'label'>> {
  const { status, ms } = await loadStatus();
  return { tone: status ? 'ok' : 'red', state: status ? 'Connected' : 'Not reachable', detail: status ? `Answered in about ${ms} ms` : undefined };
}

async function checkAuth(): Promise<Omit<Row, 'label'>> {
  const auth = await reach(`${BASE}/auth/v1/health`, { headers: { apikey: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? '' } });
  return { tone: auth.ok ? 'ok' : 'red', state: auth.ok ? 'Running' : 'Not responding', detail: auth.ok ? undefined : 'Admins may not be able to sign in.' };
}

async function checkFunction(name: string, detail: string): Promise<Omit<Row, 'label'>> {
  const { ok } = await reach(`${BASE}/functions/v1/${name}`, { method: 'OPTIONS' });
  return { tone: ok ? 'ok' : 'red', state: ok ? 'Responding' : 'Not responding', detail };
}

async function checkPushQueue(): Promise<Omit<Row, 'label'> | null> {
  const p = (await loadStatus()).status?.push;
  if (!p) return null; // the Database row and the message below already say that nothing could be read
  return {
    ...pushSignal(p),
    detail: `${p.waiting === null ? 'Notices from the last 24 hours not yet sent.' : `${p.waiting} being tried now. Not sent and no longer tried: ${p.givenUp24h ?? 0} in the last 24 hours, ${p.givenUp7d ?? 0} in 7 days. A notice for a phone that is not registered, or that Google refused, is not counted here.`} ${p.lastSentAt ? `Last one was sent ${ago(p.lastSentAt)}.` : 'No push has been sent yet.'}`,
  };
}

async function checkCrashes(): Promise<Omit<Row, 'label'>> {
  const { supabase } = await requireAdmin();
  const res = await supabase.rpc('admin_client_errors', { p_days: 1, p_limit: 1 });
  const crashes = parseClientErrors(res.error ? null : res.data);
  return {
    tone: !crashes ? 'gray' : crashes.total === 0 ? 'ok' : 'wait',
    state: !crashes ? 'Not loaded' : crashes.total === 0 ? 'None reported' : `${crashes.total} reported`,
    detail: <Link href="/settings?tab=errors&days=1">Open the crash reports</Link>,
  };
}

async function StorageAndJobs() {
  const { status: s } = await loadStatus();
  if (!s) return <LoadError />;
  return (
    <>
      <div className="card col" style={{ gap: 0 }}>
        <h2 className="h2" style={{ paddingBottom: 12 }}>Storage</h2>
        <div className="srow"><div className="fx xb">Database size</div><div className="st b">{formatBytes(s.databaseBytes)}</div></div>
        {s.storage.length === 0 ? <div className="srow"><div className="fx mut">No files stored yet.</div></div> : null}
        {s.storage.map((b) => (
          <div key={b.bucket} className="srow">
            <div className="fx"><div className="xb">{b.bucket}</div><div className="mut" style={{ fontSize: 12.5 }}>{b.objects} {b.objects === 1 ? 'file' : 'files'}</div></div>
            <div className="st b">{formatBytes(b.bytes)}</div>
          </div>
        ))}
        <div className="mut" style={{ fontSize: 12.5, paddingTop: 12, borderTop: '1px solid var(--line)' }}>Compare these with your plan limits in the Supabase dashboard.</div>
      </div>

      <div className="card col" style={{ gap: 0 }}>
        <h2 className="h2" style={{ paddingBottom: 12 }}>Scheduled jobs</h2>
        {s.cron === null ? <div className="mut">The scheduler cannot be read from here.</div> : null}
        {s.cron?.length === 0 ? <div className="mut">No scheduled jobs found.</div> : null}
        {s.cron?.map((c) => (
          <div key={c.name} className="srow">
            <div className="fx"><div className="xb">{c.name}</div><div className="mut" style={{ fontSize: 12.5 }}>{c.lastRunAt ? `Last ran ${ago(c.lastRunAt)}` : 'Has not run yet'}{c.failed24h ? ` · ${c.failed24h} failed in the last 24 hours` : ''}</div></div>
            <div className="st"><Chip tone={cronSignal(c).tone}>{cronSignal(c).state}</Chip></div>
          </div>
        ))}
      </div>
    </>
  );
}

/** System status: live checks of the services the platform depends on. Read-only, and no key or secret is ever shown. */
export async function SystemView() {
  await requireAdmin();
  const turnstile = !!process.env.TURNSTILE_SECRET_KEY && !!process.env.NEXT_PUBLIC_TURNSTILE_SITE_KEY;
  return (
    <div className="col" style={{ gap: 20 }}>
      <div className="card col" style={{ gap: 0 }}>
        <h2 className="h2" style={{ paddingBottom: 12 }}>Services</h2>
        <Live label="Database" check={checkDatabase} />
        <Live label="Sign-in service (Supabase Auth)" check={checkAuth} />
        <Live label="Emailed sign-in codes (Edge Function)" check={() => checkFunction('admin-2fa', 'Checks that the function answers. It does not send an email.')} />
        <Live label="Push notifications (Edge Function)" check={() => checkFunction('send-push', 'Checks that the function answers. It does not send a notification.')} />
        <StatusRow label="Cloudflare Turnstile (bot check at sign-in)" tone={turnstile ? 'ok' : 'wait'} state={turnstile ? 'Configured' : 'Not configured'} detail={turnstile ? 'The keys are set on the server (never shown here).' : 'Without it a production portal refuses every sign-in.'} />
        <Live label="Push queue" check={checkPushQueue} />
        <Live label="App crashes, last 24 hours" check={checkCrashes} />
      </div>

      <Suspense fallback={<div className="card mut" role="status">Loading storage and scheduled jobs...</div>}>
        <StorageAndJobs />
      </Suspense>

      <div className="card col" style={{ gap: 8 }}>
        <h2 className="h2">Fixed settings and what is not visible here</h2>
        <div className="mut" style={{ fontSize: 13.5, lineHeight: 1.6 }}>
          Time zone: Asia/Karachi (all dates, and &ldquo;today&rdquo; on the dashboard). App language: English.<br />
          Not visible from the portal: Twilio and WhatsApp configuration (check the Twilio and Supabase Auth settings) and database backups (check the Supabase dashboard). They are not shown here because the portal cannot read them.
        </div>
      </div>
    </div>
  );
}
