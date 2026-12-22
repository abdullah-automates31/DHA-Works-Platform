import type { ReactNode } from 'react';
import Link from 'next/link';
import { LoadError } from '@/components/ListBits';
import { Chip } from '@/components/ui';
import { requireAdmin } from '@/lib/auth';
import { ago } from '@/lib/format';
import { parseClientErrors, parseSystemStatus } from './parse';
import { cronSignal, formatBytes, pushSignal } from './rules';

type Tone = 'ok' | 'wait' | 'red' | 'gray';
type Row = { label: string; tone: Tone; state: string; detail?: ReactNode };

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

/** System status: live checks of the services the platform depends on. Read-only, and no key or secret is ever shown. */
export async function SystemView() {
  const { supabase } = await requireAdmin();
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL ?? '';
  const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? '';
  const [rpcCall, auth, mail, push, crashCall] = await Promise.all([
    timed(supabase.rpc('admin_system_status')),
    reach(`${url}/auth/v1/health`, { headers: { apikey: anon } }),
    reach(`${url}/functions/v1/admin-2fa`, { method: 'OPTIONS' }),
    reach(`${url}/functions/v1/send-push`, { method: 'OPTIONS' }),
    supabase.rpc('admin_client_errors', { p_days: 1, p_limit: 1 }),
  ]);
  const crashes = parseClientErrors(crashCall.error ? null : crashCall.data);
  const rpc = rpcCall.value;
  const dbMs = rpcCall.ms;
  const s = parseSystemStatus(rpc.error ? null : rpc.data);
  const turnstile = !!process.env.TURNSTILE_SECRET_KEY && !!process.env.NEXT_PUBLIC_TURNSTILE_SITE_KEY;

  const services: Row[] = [
    { label: 'Database', tone: s ? 'ok' : 'red', state: s ? 'Connected' : 'Not reachable', detail: s ? `Answered in about ${dbMs} ms` : undefined },
    { label: 'Sign-in service (Supabase Auth)', tone: auth.ok ? 'ok' : 'red', state: auth.ok ? 'Running' : 'Not responding', detail: auth.ok ? undefined : 'Admins may not be able to sign in.' },
    { label: 'Emailed sign-in codes (Edge Function)', tone: mail.ok ? 'ok' : 'red', state: mail.ok ? 'Responding' : 'Not responding', detail: 'Checks that the function answers. It does not send an email.' },
    { label: 'Push notifications (Edge Function)', tone: push.ok ? 'ok' : 'red', state: push.ok ? 'Responding' : 'Not responding', detail: 'Checks that the function answers. It does not send a notification.' },
    { label: 'Cloudflare Turnstile (bot check at sign-in)', tone: turnstile ? 'ok' : 'wait', state: turnstile ? 'Configured' : 'Not configured', detail: turnstile ? 'The keys are set on the server (never shown here).' : 'Without it a production portal refuses every sign-in.' },
  ];
  if (s) {
    const p = s.push;
    services.push({
      label: 'Push queue',
      ...pushSignal(p),
      detail: `${p.waiting === null ? 'Notices from the last 24 hours not yet sent.' : `${p.waiting} being tried now. Not sent and no longer tried: ${p.givenUp24h ?? 0} in the last 24 hours, ${p.givenUp7d ?? 0} in 7 days. A notice for a phone that is not registered, or that Google refused, is not counted here.`} ${s.push.lastSentAt ? `Last one was sent ${ago(s.push.lastSentAt)}.` : 'No push has been sent yet.'}`,
    });
  }
  services.push({
    label: 'App crashes, last 24 hours',
    tone: !crashes ? 'gray' : crashes.total === 0 ? 'ok' : 'wait',
    state: !crashes ? 'Not loaded' : crashes.total === 0 ? 'None reported' : `${crashes.total} reported`,
    detail: <Link href="/settings?tab=errors&days=1">Open the crash reports</Link>,
  });

  return (
    <div className="col" style={{ gap: 20 }}>
      <div className="card col" style={{ gap: 0 }}>
        <h2 className="h2" style={{ paddingBottom: 12 }}>Services</h2>
        {services.map((r) => (
          <div key={r.label} className="srow">
            <div className="fx"><div className="xb">{r.label}</div>{r.detail ? <div className="mut" style={{ fontSize: 12.5 }}>{r.detail}</div> : null}</div>
            <div className="st"><Chip tone={r.tone}>{r.state}</Chip></div>
          </div>
        ))}
      </div>

      {!s ? <LoadError /> : null}
      {s ? (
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
      ) : null}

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
