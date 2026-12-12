import Link from 'next/link';
import { PillRow } from '@/components/ListBits';
import { PortalFrame } from '@/components/PortalFrame';
import { ShowMore } from '@/components/ShowMore';
import { Chip } from '@/components/ui';
import { parseDashboard } from '@/features/dashboard/parse';
import {
  ACTIVITY_CHIP,
  activityHref,
  agoText,
  attentionHref,
  feeRows,
  barPercent,
  dateLine,
  KIND_CHIP,
  maxStage,
  oldestText,
  OVERDUE_HREF,
  parseCustomRange,
  parseRange,
  PRIORITY_CHIP,
  RANGES,
  rangeTitle,
  STAGE_ROWS,
  stageHref,
  upcomingHref,
} from '@/features/dashboard/rules';
import { requireSession } from '@/lib/auth';
import { dateTime, rupees } from '@/lib/format';

export const metadata = { title: 'Dashboard' };

const FEE_TONE = { green: 'c-ok', red: 'c-red', amber: 'c-wait', gray: 'c-gray' } as const;
const MINI = { border: '1px solid var(--line)', borderRadius: 12, padding: '14px' } as const;
const BAR = { green: '#0B3A73', red: '#C0392B', gray: '#8497AE' } as const;

/**
 * A02. Current state first (applications, reports, jobs, what needs attention), then what happened in the chosen period.
 * The period pills change only the period figures and the activity list, never the waiting counts or the stages.
 */
export default async function DashboardPage({ searchParams }: { searchParams: Promise<{ range?: string; from?: string; to?: string }> }) {
  const sp = await searchParams;
  // A custom range needs two valid dates; until then the figures are for today and the form says what is missing (migration 0103).
  const wantsCustom = sp.range === 'custom';
  const custom = wantsCustom ? parseCustomRange(sp.from, sp.to) : null;
  const customOk = custom && custom.ok ? custom : null;
  const range = wantsCustom ? 'today' : parseRange(sp.range);
  const { supabase, user } = await requireSession();
  const { data, error } = await supabase.rpc('admin_dashboard', { p_range: customOk ? customOk.rpc : range });
  const d = parseDashboard(error ? null : data);
  const max = maxStage(d.stages);
  const workersOldest = oldestText(d.workers.count, d.workers.oldestSince);
  const residentsOldest = oldestText(d.residents.count, d.residents.oldestSince);
  const preset = RANGES.find((r) => r.key === range) ?? RANGES[0];
  const period = customOk ? customOk.title : rangeTitle(range);
  const jobsLabel = customOk ? `Jobs posted ${customOk.title}` : preset.jobs;
  const activityLabel = customOk ? customOk.label : preset.activity;
  const isToday = !customOk && range === 'today';
  const p = d.period;
  const ops = d.todayOps;
  const fees = d.fees;
  const summary = [
    { n: p.workersRegistered, label: p.workersRegistered === 1 ? 'new worker' : 'new workers' },
    { n: p.residentsRegistered, label: p.residentsRegistered === 1 ? 'new resident' : 'new residents' },
    { n: p.jobsPosted, label: 'jobs posted' },
    { n: p.jobsCompleted, label: 'jobs completed' },
    { n: p.reportsFiled, label: 'reports filed' },
    { n: p.reportsResolved, label: 'reports resolved' },
  ];

  return (
    <PortalFrame
      supabase={supabase}
      user={user}
      active="/dashboard"
      title="Dashboard"
      sub={dateLine()}
      right={<PillRow active={wantsCustom ? 'custom' : range} pills={[...RANGES.map((r) => ({ key: r.key as string, label: r.label as string, href: r.key === 'today' ? '/dashboard' : `/dashboard?range=${r.key}` })), { key: 'custom', label: 'Custom', href: '/dashboard?range=custom' }]} />}
    >
      {wantsCustom ? (
        <form method="get" action="/dashboard" className="card row wrap g8" style={{ alignItems: 'flex-end' }}>
          <input type="hidden" name="range" value="custom" />
          <label className="col" style={{ gap: 4 }}><span className="mut b" style={{ fontSize: 13 }}>From (included)</span><input className="inp" type="date" name="from" min="2020-01-01" defaultValue={customOk?.from ?? sp.from ?? ''} required /></label>
          <label className="col" style={{ gap: 4 }}><span className="mut b" style={{ fontSize: 13 }}>To (included)</span><input className="inp" type="date" name="to" min="2020-01-01" defaultValue={customOk?.to ?? sp.to ?? ''} required /></label>
          <button className="btn" type="submit">Show</button>
          <span className="mut" style={{ fontSize: 13 }}>{customOk ? 'Whole Karachi days, both dates included. At most one year.' : custom && !custom.ok && (sp.from || sp.to) ? `${custom.hint} Until then the figures are for today.` : 'Choose two dates. Until then the figures are for today.'}</span>
        </form>
      ) : null}
      {error ? <div className="note red" role="alert">The numbers could not be loaded. Reload the page. If it keeps happening, sign out and in again.</div> : null}

      <div className="grid4">
        <Link className="card stat" href="/workers">
          <span>Workers to review</span>
          <b>{d.workers.count}</b>
          {workersOldest ? <span className="chip c-wait" style={{ alignSelf: 'flex-start' }}>{workersOldest}</span> : <span className="chip c-ok" style={{ alignSelf: 'flex-start' }}>Nobody waiting</span>}
        </Link>
        <Link className="card stat" href="/residents">
          <span>Residents to review</span>
          <b>{d.residents.count}</b>
          {residentsOldest ? <span className="chip c-wait" style={{ alignSelf: 'flex-start' }}>{residentsOldest}</span> : <span className="chip c-ok" style={{ alignSelf: 'flex-start' }}>Nobody waiting</span>}
        </Link>
        <Link className="card stat" href="/reports">
          <span>Open reports</span>
          <b>{d.reports.count}</b>
          <span className="row wrap g8">
            {d.reports.unsafe > 0 ? <span className="chip c-red">{d.reports.unsafe} unsafe</span> : null}
            {d.reports.high > 0 ? <span className="chip c-wait">{d.reports.high} poor work</span> : null}
            {d.reports.unsafe === 0 && d.reports.high === 0 ? <span className="chip c-ok">No unsafe cases</span> : null}
          </span>
        </Link>
        <Link className="card stat" href={isToday ? '/jobs?today=1' : '/jobs'}>
          <span>{jobsLabel}</span>
          <b>{p.jobsPosted}</b>
          <span className="chip c-ok" style={{ alignSelf: 'flex-start' }}>{d.jobsToday.inProgress} in progress now</span>
        </Link>
      </div>

      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1.5fr) minmax(0,1fr)', alignItems: 'start' }}>
        <div className="card col" style={{ gap: 14 }}>
          <div className="row sb wrap">
            <h2 className="h2">Today&apos;s operations</h2>
            <span className="mut b" style={{ fontSize: 13 }}>Karachi time, today only</span>
          </div>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(120px, 1fr))', gap: 12 }}>
            <Link className="stat" href="/jobs?stage=scheduled" style={MINI}>
              <span>Scheduled today</span>
              <b>{ops.scheduledToday}</b>
            </Link>
            <Link className="stat" href="/jobs?status=in_progress" style={MINI}>
              <span>In progress now</span>
              <b>{ops.inProgress}</b>
            </Link>
            <div className="stat" style={MINI}>
              <span>Completed today</span>
              <b>{ops.completedToday}</b>
            </div>
            <Link className="stat" href={OVERDUE_HREF} style={MINI}>
              <span>Overdue visits</span>
              <b style={ops.overdue > 0 ? { color: '#99191A' } : undefined}>{ops.overdue}</b>
            </Link>
          </div>
          <div className="col" style={{ gap: 0 }}>
            <div className="row sb wrap" style={{ marginBottom: 6 }}>
              <h3 className="xb" style={{ fontSize: 14, margin: 0 }}>Upcoming schedule</h3>
              <span className="mut b" style={{ fontSize: 13 }}>Next visits, earliest first</span>
            </div>
            {ops.upcoming.length === 0 ? (
              <div className="mut" style={{ padding: '14px 0 6px', borderTop: '1px solid var(--line)' }}>No visits are scheduled from now on.</div>
            ) : null}
            <ShowMore noun="visits">
            {ops.upcoming.map((u) => (
              <Link key={u.id} className="row" href={upcomingHref(u)} style={{ textDecoration: 'none', color: 'inherit', padding: '11px 0', borderTop: '1px solid var(--line)', alignItems: 'flex-start' }}>
                <div className="fx" style={{ minWidth: 0 }}>
                  <div className="xb">{u.code}{u.category ? ` · ${u.category}` : ''}</div>
                  <div className="mut" style={{ fontSize: 13 }}>{[u.workerName || 'No worker', u.residentName ? `for ${u.residentName}` : ''].filter(Boolean).join(' · ')}</div>
                </div>
                <div className="col" style={{ gap: 4, alignItems: 'flex-end', flex: 'none' }}>
                  <span className="b">{dateTime(u.start)}</span>
                  <Chip tone="blue">Scheduled</Chip>
                </div>
              </Link>
            ))}
            </ShowMore>
            {ops.upcomingTotal > ops.upcoming.length ? (
              <div className="mut b" style={{ fontSize: 13, padding: '10px 0 0', borderTop: '1px solid var(--line)' }}>
                Showing the next {ops.upcoming.length} of {ops.upcomingTotal}. The rest are in <Link href="/jobs?stage=scheduled">Jobs</Link>.
              </div>
            ) : null}
          </div>
        </div>

        <div className="col" style={{ gap: 20 }}>
          <div className="card col" style={{ gap: 12 }}>
            <div className="row sb wrap">
              <h2 className="h2">DHA fees</h2>
              <Link className="b" href="/dues" style={{ fontSize: 13 }}>Open Dues</Link>
            </div>
            {feeRows(fees).map((f) => (
              <div key={f.key} className="row sb" style={{ gap: 12, alignItems: 'flex-start' }}>
                <div className="col" style={{ gap: 2, minWidth: 0 }}>
                  <span className="row g8"><span className={`chip ${FEE_TONE[f.tone]}`}>{f.label}</span></span>
                  <span className="mut" style={{ fontSize: 13 }}>{f.note}</span>
                </div>
                <b style={{ fontSize: 20, fontVariantNumeric: 'tabular-nums', flex: 'none' }}>{rupees(f.amount)}</b>
              </div>
            ))}
            {fees.credit > 0 ? <div className="mut" style={{ fontSize: 13 }}>Workers also hold {rupees(fees.credit)} in credit (paid more than they owed).</div> : null}
            <div className="mut" style={{ fontSize: 12.5, borderTop: '1px solid var(--line)', paddingTop: 10 }}>
              The DHA fee only. Cash a worker collects from a resident is the worker&apos;s money and is not counted here.
            </div>
          </div>
          <div className="card col" style={{ gap: 12 }}>
            <div className="row sb">
              <h2 className="h2">Jobs by stage</h2>
              <span className="mut b" style={{ fontSize: 13 }}>Now</span>
            </div>
            <ShowMore noun="stages" divider={false}>
            {STAGE_ROWS.map((s) => (
              <Link className="row" key={s.key} href={stageHref(s.key)} style={{ textDecoration: 'none', color: 'inherit' }} aria-label={`${s.label}: ${d.stages[s.key]} jobs. Open the list`}>
                <span className="b" style={{ width: 112 }}>{s.label}</span>
                <div className="fx" style={{ height: 10, borderRadius: 5, background: '#E9EEF6' }} aria-hidden="true">
                  <div style={{ width: `${barPercent(d.stages[s.key], max)}%`, height: '100%', borderRadius: 5, background: BAR[s.tone] }} />
                </div>
                <b style={{ width: 32, textAlign: 'right' }}>{d.stages[s.key]}</b>
              </Link>
            ))}
            </ShowMore>
          </div>
        </div>
      </div>

      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1fr)', alignItems: 'start' }}>
        <div id="attention" className="card col" style={{ gap: 4, padding: '20px 20px 8px' }}>
          <div className="row sb wrap" style={{ marginBottom: 8 }}>
            <h2 className="h2">Needs attention{d.attentionTotal > 0 ? ` (${d.attentionTotal})` : ''}</h2>
            <span className="mut b" style={{ fontSize: 13 }}>Most urgent first, then oldest</span>
          </div>
          {d.attention.length === 0 ? (
            <div className="mut" style={{ padding: '14px 0 18px', borderTop: '1px solid var(--line)' }}>Nothing needs attention right now.</div>
          ) : null}
          <ShowMore noun="items needing attention">
          {d.attention.map((a) => {
            const chip = KIND_CHIP[a.kind];
            const pr = PRIORITY_CHIP[a.priority];
            return (
              <Link key={`${a.kind}-${a.id}`} className="row" href={attentionHref(a)} style={{ textDecoration: 'none', color: 'inherit', padding: '14px 0', borderTop: '1px solid var(--line)', alignItems: 'flex-start' }}>
                <Chip tone={chip.tone}>{chip.label}</Chip>
                <div className="fx" style={{ minWidth: 0 }}>
                  <div className="xb">{a.title}</div>
                  <div className="mut" style={{ fontSize: 13 }}>
                    {a.person && !a.detail.includes(a.person) ? [a.detail, a.person].filter(Boolean).join(' · ') : a.detail || a.person}
                  </div>
                </div>
                <div className="col" style={{ gap: 4, alignItems: 'flex-end', flex: 'none' }}>
                  <span className="row g8">
                    {a.status ? <span className="mut b" style={{ fontSize: 12.5 }}>{a.status}</span> : null}
                    <Chip tone={pr.tone}>{pr.label}</Chip>
                  </span>
                  <span className="mut b" style={{ fontSize: 13 }}>{agoText(a.since)}</span>
                </div>
              </Link>
            );
          })}
          </ShowMore>
          {d.attentionTotal > d.attention.length ? (
            <div className="mut b" style={{ fontSize: 13, padding: '12px 0', borderTop: '1px solid var(--line)' }}>
              Showing the {d.attention.length} most urgent of {d.attentionTotal}. The rest are in{' '}
              <Link href="/reports">Reports</Link>, <Link href="/workers">Workers</Link>, <Link href="/residents">Residents</Link> and{' '}
              <Link href="/jobs/cancellations">Cancellation requests</Link>.
            </div>
          ) : null}
        </div>

      </div>

      <div className="card col" style={{ gap: 4, padding: '20px 20px 8px' }}>
        <div className="row sb wrap" style={{ marginBottom: 4 }}>
          <h2 className="h2">Recent activity</h2>
          <span className="mut b" style={{ fontSize: 13 }}>{activityLabel}, newest first</span>
        </div>
        <div className="row wrap" style={{ gap: '6px 18px', padding: '4px 0 12px' }}>
          {summary.map((s) => (
            <span key={s.label} className="mut b" style={{ fontSize: 13 }}>
              <b style={{ color: 'var(--ink)', fontSize: 15 }}>{s.n}</b> {s.label}
            </span>
          ))}
        </div>
        {d.activity.length === 0 ? (
          <div className="mut" style={{ padding: '14px 0 18px', borderTop: '1px solid var(--line)' }}>Nothing recorded {period}. This list shows registrations, decisions, job events, reports and account changes.</div>
        ) : null}
        <ShowMore noun="activity">
        {d.activity.map((a, i) => {
          const chip = ACTIVITY_CHIP[a.kind];
          return (
            <Link key={`${a.kind}-${a.linkId}-${a.at}-${i}`} className="row" href={activityHref(a)} style={{ textDecoration: 'none', color: 'inherit', padding: '11px 0', borderTop: '1px solid var(--line)' }}>
              <Chip tone={chip.tone}>{chip.label}</Chip>
              <div className="fx" style={{ minWidth: 0 }}>
                <span className="b">{a.text}</span>
                {a.ref ? <span className="mut" style={{ fontSize: 13 }}> · {a.ref}</span> : null}
              </div>
              <span className="mut b" style={{ fontSize: 13, flex: 'none' }}>{agoText(a.at)}</span>
            </Link>
          );
        })}
        </ShowMore>
      </div>
    </PortalFrame>
  );
}
