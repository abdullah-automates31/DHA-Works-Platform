import Link from 'next/link';
import { PillRow, TabBar } from '@/components/ListBits';
import { PortalFrame } from '@/components/PortalFrame';
import { BarRows, TrendChart } from '@/components/Charts';
import { Panel, Tile, Tiles } from '@/components/AnalyticsBits';
import { count, list, num, obj, series, str, type J } from '@/features/analytics/parse';
import {
  duration,
  EXPORTS,
  fmtNum,
  parseCustom,
  parseRange,
  parseSection,
  pct,
  periodText,
  RANGES,
  SECTIONS,
  type Section,
} from '@/features/analytics/rules';
import { requireAdmin } from '@/lib/auth';
import { buildHref, dateTime } from '@/lib/format';

export const metadata = { title: 'Analytics' };

const REPORT_KIND: Record<string, string> = { unsafe: 'Felt unsafe', cash_price: 'Cash or price', no_show: 'Did not come', poor_work: 'Poor work', rude_damage: 'Rude or damage', other: 'Other' };
const ACTION: Record<string, string> = { no_action: 'No action', warning: 'Warning', suspend: 'Suspended', none: 'No action recorded' };
const METHOD: Record<string, string> = { jazzcash: 'JazzCash', easypaisa: 'Easypaisa', bank: 'Bank', sadapay: 'SadaPay', nayapay: 'NayaPay', raast: 'Raast', other: 'Other', office_cash: 'Office cash' };
const STAFF_COLS: { key: string; label: string }[] = [
  { key: 'verification_approve', label: 'Approved' },
  { key: 'verification_reject', label: 'Rejected' },
  { key: 'verification_ask_for_changes', label: 'Changes asked' },
  { key: 'verification_visit_hq', label: 'Visit HQ' },
  { key: 'cancellation_approved', label: 'Cancellations approved' },
  { key: 'cancellation_declined', label: 'Cancellations declined' },
  { key: 'report_resolved', label: 'Reports resolved' },
  { key: 'payment_confirmed', label: 'Payments confirmed' },
  { key: 'payment_rejected', label: 'Payments rejected' },
  { key: 'office_cash', label: 'Office cash' },
  { key: 'fee_waived', label: 'Fees waived' },
  { key: 'helpline_call', label: 'Helpline calls' },
];

const num0 = { textAlign: 'right' as const, fontVariantNumeric: 'tabular-nums' as const };

export default async function AnalyticsPage({ searchParams }: { searchParams: Promise<{ section?: string; range?: string; from?: string; to?: string; e?: string }> }) {
  const sp = await searchParams;
  const section = parseSection(sp.section);
  const wantsCustom = sp.range === 'custom';
  const custom = wantsCustom ? parseCustom(sp.from, sp.to) : null;
  const customOk = custom && custom.ok ? custom : null;
  const range = parseRange(sp.range);
  const rpcRange = customOk ? customOk.rpc : range;
  const { supabase, user } = await requireAdmin();
  const { data, error } = await supabase.rpc('admin_analytics', { p_section: section, p_range: rpcRange });
  const d = obj(error ? null : data);
  const w = obj(d.window);
  const grain = str(w, 'grain') ?? 'day';
  const cur = obj(d.current);
  const prev = obj(d.previous);
  const extra = obj(d.extra);
  const rows = series(d.series);
  const keep = customOk ? { range: 'custom', from: customOk.from, to: customOk.to } : { range };
  const href = (p: Record<string, string | undefined>) => buildHref('/analytics', { section, ...keep, ...p });
  const period = periodText(str(w, 'day_from'), str(w, 'day_to'));
  const exportRange = customOk ? customOk.rpc : range;

  return (
    <PortalFrame
      supabase={supabase}
      user={user}
      active="/analytics"
      title="Analytics"
      sub={period ? `${period} · Karachi time · compared with the period just before` : 'Karachi time'}
      right={<Link className="btn soft sm" href="/analytics/monthly" prefetch={false}>Monthly report</Link>}
    >
      <TabBar active={section} tabs={SECTIONS.map((s) => ({ key: s.key, label: s.label, href: href({ section: s.key }) }))} />
      <PillRow
        active={wantsCustom ? 'custom' : range}
        pills={[
          ...RANGES.map((r) => ({ key: r.key as string, label: r.label as string, href: buildHref('/analytics', { section, range: r.key }) })),
          { key: 'custom', label: 'Custom', href: buildHref('/analytics', { section, range: 'custom' }) },
        ]}
      />
      {wantsCustom ? (
        <form method="get" action="/analytics" className="card row wrap g8" style={{ alignItems: 'flex-end' }}>
          <input type="hidden" name="section" value={section} />
          <input type="hidden" name="range" value="custom" />
          <label className="col" style={{ gap: 4 }}><span className="mut b" style={{ fontSize: 13 }}>From (included)</span><input className="inp" type="date" name="from" min="2020-01-01" defaultValue={customOk?.from ?? sp.from ?? ''} required /></label>
          <label className="col" style={{ gap: 4 }}><span className="mut b" style={{ fontSize: 13 }}>To (included)</span><input className="inp" type="date" name="to" min="2020-01-01" defaultValue={customOk?.to ?? sp.to ?? ''} required /></label>
          <button className="btn" type="submit">Show</button>
          <span className="mut" style={{ fontSize: 13 }}>
            {customOk ? 'Whole Karachi days, both dates included. Up to two years.' : custom && !custom.ok && (sp.from || sp.to) ? `${custom.hint} Until then the last 30 days are shown.` : 'Choose two dates. Until then the last 30 days are shown.'}
          </span>
        </form>
      ) : null}
      {sp.e === 'limit' ? <div className="note red" role="alert">You have made 10 exports in the last hour. Try again later.</div> : null}
      {sp.e === 'export' ? <div className="note red" role="alert">The export could not be made. Try again.</div> : null}
      {error ? <div className="note red" role="alert">The numbers could not be loaded. Reload the page. If it keeps happening, sign out and in again.</div> : null}

      {!error ? <SectionView section={section} cur={cur} prev={prev} extra={extra} rows={rows} grain={grain} /> : null}

      {/* Plain links without the download attribute: the file downloads anyway (Content-Disposition), and a refusal can show its message on this page. */}
      <Panel title="Export as CSV" sub={`${period || 'This period'} · at most 10,000 rows · 10 exports an hour`}>
        <div className="row wrap g8">
          {EXPORTS.map((e) => (
            <a key={e.key} className="btn out sm" href={buildHref('/analytics/export', { kind: e.key, range: exportRange })}>
              {e.label}
            </a>
          ))}
        </div>
        <div className="row wrap g8" style={{ alignItems: 'center' }}>
          <span className="mut b" style={{ fontSize: 13 }}>All time:</span>
          {EXPORTS.map((e) => (
            <a key={e.key} className="b" style={{ fontSize: 13 }} href={buildHref('/analytics/export', { kind: e.key, range: 'all' })}>{e.label}</a>
          ))}
        </div>
        <div className="mut" style={{ fontSize: 12.5 }}>
          Each list is dated by: {EXPORTS.map((e) => `${e.label.toLowerCase()} ${e.note}`).join('; ')}. Phone numbers, CNIC, email, addresses, plot and lane, payment references,
          codes and file paths are never exported. Every export is recorded in the audit log.
        </div>
      </Panel>
      <div className="mut" style={{ fontSize: 12.5 }}>As of {dateTime(str(d, 'as_of'))}. Definitions: docs/ANALYTICS.md.</div>
    </PortalFrame>
  );
}

function SectionView(p: { section: Section; cur: J; prev: J; extra: J; rows: ReturnType<typeof series>; grain: string }) {
  switch (p.section) {
    case 'overview': return <Overview {...p} />;
    case 'jobs': return <Jobs {...p} />;
    case 'money': return <Money {...p} />;
    case 'quality': return <Quality {...p} />;
    case 'workers': return <Workers {...p} />;
    case 'residents': return <Residents {...p} />;
    case 'staff': return <Staff {...p} />;
  }
}

// Each bar is dated by its own event, so a job posted before the period can be completed inside it (13 Dec 2026, DEV).
const JOBS_CHART_NOTE = 'Each bar counts what happened in that day, week or month: a job completed or cancelled here may have been posted earlier, so these bars do not have to match the jobs posted below.';

type P = { cur: J; prev: J; extra: J; rows: ReturnType<typeof series>; grain: string };

function rate(o: J, part: string): number | null {
  const posted = count(o, 'posted');
  return posted ? Math.round((count(o, 'cohort', part) / posted) * 1000) / 10 : null;
}

function Overview({ cur, prev, extra, rows, grain }: P) {
  const j = obj(cur.jobs), pj = obj(prev.jobs), m = obj(cur.money), pm = obj(prev.money), q = obj(cur.quality), pq = obj(prev.quality);
  const pe = obj(cur.people), pp = obj(prev.people);
  const cr = rate(j, 'completed');
  const rating = num(q, 'rating_avg');
  return (
    <>
      <Tiles>
        <Tile label="Jobs posted" value={count(j, 'posted')} prev={count(pj, 'posted')} />
        <Tile label="Jobs completed" value={count(j, 'completed')} prev={count(pj, 'completed')} />
        <Tile label="Completed so far" value={cr} text={cr === null ? '–' : `${cr}%`} note="of the jobs posted in this period" />
        <Tile label="Estimated job value" value={count(m, 'accepted_value')} prev={count(pm, 'accepted_value')} money note="accepted quotes, not money paid" />
        <Tile label="DHA fees accrued" value={count(m, 'fees_accrued')} prev={count(pm, 'fees_accrued')} money />
        <Tile label="DHA fees collected" value={count(m, 'fees_collected')} prev={count(pm, 'fees_collected')} money note="confirmed payments" />
        <Tile label="Average rating" value={rating} text={rating === null ? '–' : `${rating.toFixed(2)} / 5`} note={`${count(q, 'reviews')} reviews (previous ${num(pq, 'rating_avg')?.toFixed(2) ?? '–'})`} />
        <Tile label="New approved workers" value={count(pe, 'workers_approved')} prev={count(pp, 'workers_approved')} />
      </Tiles>
      <Panel title="Jobs over time" sub={`By ${grain}`}>
        <TrendChart rows={rows} grain={grain} title="Jobs posted, completed and cancelled" series={[{ key: 'posted', label: 'Posted' }, { key: 'completed', label: 'Completed' }, { key: 'cancelled', label: 'Cancelled' }]} note={JOBS_CHART_NOTE} />
      </Panel>
      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1fr) minmax(0,1fr)' }}>
        <Outcomes j={j} />
        <Panel title="Kept apart, never added together" sub="Dated when each happened">
          <BarRows rows={[
            { label: 'Cancelled by resident', value: count(j, 'cancelled_resident') },
            { label: 'Cancelled by staff', value: count(j, 'cancelled_staff') },
            { label: 'Expired, never booked', value: count(j, 'expired_unbooked') },
            { label: 'Closed without a visit', value: count(j, 'closed_no_visit') },
            { label: 'Visit started late', value: count(q, 'late_started') },
            { label: 'Visit never started', value: count(q, 'never_started') },
            { label: '"Did not come" reports', value: count(q, 'no_show_reports') },
          ]} />
        </Panel>
      </div>
      <FeesNow extra={extra} />
    </>
  );
}

function Outcomes({ j }: { j: J }) {
  const posted = count(j, 'posted');
  const rows = [
    { label: 'Completed', value: count(j, 'cohort', 'completed') },
    { label: 'Still open or in progress', value: count(j, 'cohort', 'active') },
    { label: 'Cancelled', value: count(j, 'cohort', 'cancelled') },
    { label: 'Expired, never booked', value: count(j, 'cohort', 'expired_unbooked') },
    { label: 'Closed without a visit', value: count(j, 'cohort', 'closed_no_visit') },
    { label: 'Disputed', value: count(j, 'cohort', 'disputed') },
  ];
  return (
    <Panel title="What happened to the jobs posted" sub={`${fmtNum(posted)} jobs, where each stands now`}>
      <BarRows rows={rows.map((r) => ({ ...r, note: pct(r.value, posted) }))} />
      <div className="mut" style={{ fontSize: 12.5 }}>Each job is in one line only, so the lines add up to the jobs posted. Recent jobs may still finish, so these shares can still change.</div>
    </Panel>
  );
}

function FeesNow({ extra }: { extra: J }) {
  const f = obj(extra.fees_now);
  if (!Object.keys(f).length) return null;
  return (
    <Panel title="DHA fees right now" sub="Not for a period: as of this moment">
      <Tiles>
        <Tile label="Outstanding" value={count(f, 'outstanding')} money note="owed and not yet paid" />
        <Tile label="Awaiting confirmation" value={count(f, 'awaiting')} money note={`${count(f, 'awaiting_count')} payments sent`} />
        <Tile label="Worker credit" value={count(f, 'credit')} money note="paid more than they owed" />
      </Tiles>
    </Panel>
  );
}

function Jobs({ cur, prev, rows, grain }: P) {
  const sp = obj(cur.speed);
  const speed = [
    { label: 'Posted to first quote', s: obj(sp.first_quote) },
    { label: 'Posted to booked', s: obj(sp.booking) },
    { label: 'Visit started to completed', s: obj(sp.visit_to_completion) },
  ];
  const f = obj(cur.funnel);
  const posted = count(f, 'posted');
  return (
    <>
      <Tiles>
        <Tile label="Posted" value={count(cur, 'posted')} prev={count(prev, 'posted')} />
        <Tile label="Booked" value={count(cur, 'booked')} prev={count(prev, 'booked')} note="quote accepted" />
        <Tile label="Completed" value={count(cur, 'completed')} prev={count(prev, 'completed')} />
        <Tile label="Paid" value={count(cur, 'paid')} prev={count(prev, 'paid')} note="cash recorded by the worker" />
        <Tile label="Cancelled by resident" value={count(cur, 'cancelled_resident')} prev={count(prev, 'cancelled_resident')} invert />
        <Tile label="Cancelled by staff" value={count(cur, 'cancelled_staff')} prev={count(prev, 'cancelled_staff')} invert />
        <Tile label="Expired, never booked" value={count(cur, 'expired_unbooked')} prev={count(prev, 'expired_unbooked')} invert />
        <Tile label="Closed without a visit" value={count(cur, 'closed_no_visit')} prev={count(prev, 'closed_no_visit')} invert />
      </Tiles>
      <Panel title="Jobs over time" sub={`By ${grain}`}>
        <TrendChart rows={rows} grain={grain} title="Jobs posted, completed and cancelled" series={[{ key: 'posted', label: 'Posted' }, { key: 'completed', label: 'Completed' }, { key: 'cancelled', label: 'Cancelled' }]} note={JOBS_CHART_NOTE} />
      </Panel>
      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1fr) minmax(0,1fr)' }}>
        <Panel title="How far the jobs got" sub="Jobs posted in this period">
          <BarRows rows={[
            { label: 'Posted', value: posted },
            { label: 'Got a quote', value: count(f, 'quoted'), note: pct(count(f, 'quoted'), posted) },
            { label: 'Booked', value: count(f, 'booked'), note: pct(count(f, 'booked'), posted) },
            { label: 'Started', value: count(f, 'started'), note: pct(count(f, 'started'), posted) },
            { label: 'Completed', value: count(f, 'completed'), note: pct(count(f, 'completed'), posted) },
            { label: 'Paid', value: count(f, 'paid'), note: pct(count(f, 'paid'), posted) },
            { label: 'Reviewed', value: count(f, 'reviewed'), note: pct(count(f, 'reviewed'), posted) },
          ]} />
        </Panel>
        <Outcomes j={cur} />
      </div>
      <Panel title="Speed" sub="Jobs posted in this period">
        <div className="tw"><table className="tbl compact" style={{ minWidth: 0 }}>
          <thead><tr><th>Step</th><th style={num0}>Median</th><th style={num0}>9 in 10 within</th><th style={num0}>Jobs measured</th></tr></thead>
          <tbody>{speed.map((s) => (
            <tr key={s.label}><td className="b">{s.label}</td><td style={num0}>{duration(num(s.s, 'median'))}</td><td style={num0}>{duration(num(s.s, 'p90'))}</td><td style={num0}>{count(s.s, 'n')}</td></tr>
          ))}</tbody>
        </table></div>
        <div className="mut" style={{ fontSize: 12.5 }}>With fewer than 5 jobs a time is not shown.</div>
      </Panel>
      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1fr) minmax(0,1fr)' }}>
        <Breakdown title="By category" rows={list(cur.by_category).map((r) => ({ key: String(r.id), label: str(r, 'name') ?? '–', r }))} />
        <Breakdown title="By DHA phase" rows={list(cur.by_phase).map((r) => ({ key: String(r.phase), label: `Phase ${num(r, 'phase') ?? '?'}`, r }))} />
      </div>
    </>
  );
}

function Breakdown({ title, rows }: { title: string; rows: { key: string; label: string; r: J }[] }) {
  return (
    <Panel title={title} sub="Jobs posted in this period">
      <div className="tw"><table className="tbl compact" style={{ minWidth: 0 }}>
        <thead><tr><th>{title.replace('By ', '')}</th><th style={num0}>Posted</th><th style={num0}>Completed</th><th style={num0}>Cancelled</th><th style={num0}>Expired</th></tr></thead>
        <tbody>{rows.map(({ key, label, r }) => (
          <tr key={key}><td className="b">{label}</td><td style={num0}>{count(r, 'posted')}</td><td style={num0}>{count(r, 'completed')}</td><td style={num0}>{count(r, 'cancelled')}</td><td style={num0}>{count(r, 'expired')}</td></tr>
        ))}</tbody>
      </table></div>
    </Panel>
  );
}

function Money({ cur, prev, extra, rows, grain }: P) {
  const booked = count(cur, 'booked');
  const byMethod = obj(cur.collected_by_method);
  return (
    <>
      <Panel title="Estimated job value" sub="From accepted quotes. Not money paid: residents pay workers in cash">
        <Tiles>
          <Tile label="Accepted job value" value={count(cur, 'accepted_value')} prev={count(prev, 'accepted_value')} money note={`${fmtNum(booked)} jobs booked`} />
          <Tile label="Of which later cancelled" value={count(cur, 'accepted_value_cancelled')} prev={count(prev, 'accepted_value_cancelled')} money invert />
          <Tile label="Completed job value" value={count(cur, 'completed_value')} prev={count(prev, 'completed_value')} money note="by the day the job was completed" />
          <Tile label="Average booked job" value={booked ? count(cur, 'accepted_value') / booked : null} money />
        </Tiles>
      </Panel>
      <Panel title="DHA fee" sub="Each figure on its own day; never added together">
        <Tiles>
          <Tile label="Accrued" value={count(cur, 'fees_accrued')} prev={count(prev, 'fees_accrued')} money note={`${count(cur, 'fees_accrued_count')} jobs`} />
          <Tile label="Collected" value={count(cur, 'fees_collected')} prev={count(prev, 'fees_collected')} money note={`${count(cur, 'fees_collected_count')} confirmed payments`} />
          <Tile label="Waived" value={count(cur, 'fees_waived')} prev={count(prev, 'fees_waived')} money note={`${count(cur, 'fees_waived_count')} dues`} />
          <Tile label="Payments rejected" value={count(cur, 'payments_rejected')} prev={count(prev, 'payments_rejected')} invert note={`Rs ${fmtNum(count(cur, 'payments_rejected_sum'))}, not money received`} />
        </Tiles>
        <TrendChart rows={rows} grain={grain} money title="DHA fees accrued and collected" series={[{ key: 'accrued', label: 'Accrued' }, { key: 'collected', label: 'Collected' }]} />
        <div className="mut" style={{ fontSize: 12.5 }}>Collected can be more than accrued in a period: workers pay older dues, or pay in advance (credit).</div>
      </Panel>
      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1fr) minmax(0,1fr)' }}>
        <Panel title="Collected by method" sub="Confirmed payments">
          {Object.keys(byMethod).length === 0 ? <div className="mut">No payments confirmed in this period.</div> : (
            <BarRows unit="rupees" rows={Object.entries(byMethod).map(([k]) => ({ label: METHOD[k] ?? k, value: count(byMethod, k) })).sort((a, b) => b.value - a.value)} />
          )}
        </Panel>
        <Panel title="Estimated job value over time" sub={`By ${grain}`}>
          <TrendChart rows={rows} grain={grain} money title="Accepted job value" series={[{ key: 'accepted_value', label: 'Accepted' }]} />
        </Panel>
      </div>
      <FeesNow extra={extra} />
    </>
  );
}

function Quality({ cur, prev, extra, rows, grain }: P) {
  const rating = num(cur, 'rating_avg');
  const reviews = count(cur, 'reviews');
  const spread = obj(cur.spread);
  const kinds = obj(cur.reports_by_kind);
  const actions = obj(cur.resolved_by_action);
  const rt = obj(cur.resolve_time);
  return (
    <>
      <Tiles>
        <Tile label="Average rating" value={rating} text={rating === null ? '–' : `${rating.toFixed(2)} / 5`} note={`previous ${num(prev, 'rating_avg')?.toFixed(2) ?? '–'}`} />
        <Tile label="Reviews" value={reviews} prev={count(prev, 'reviews')} />
        <Tile label="Would hire again" value={null} text={pct(count(cur, 'hire_again'), reviews)} note={`${count(cur, 'hire_again')} of ${reviews}`} />
        <Tile label="Reports filed" value={count(cur, 'reports_filed')} prev={count(prev, 'reports_filed')} invert />
        <Tile label="Felt unsafe" value={count(cur, 'unsafe')} prev={count(prev, 'unsafe')} invert />
        <Tile label="Reports resolved" value={count(cur, 'reports_resolved')} prev={count(prev, 'reports_resolved')} />
        <Tile label="Time to resolve" value={null} text={duration(num(rt, 'median'))} note={`median of ${count(rt, 'n')}; 9 in 10 within ${duration(num(rt, 'p90'))}`} />
        <Tile label="Open reports now" value={count(extra, 'open_reports_now')} note="as of this moment" />
      </Tiles>
      <Panel title="Missed and late visits" sub="Three different things, counted apart">
        <Tiles>
          <Tile label="Visit started late" value={count(cur, 'late_started')} prev={count(prev, 'late_started')} invert note="more than 2 hours after the agreed time" />
          <Tile label="Visit never started" value={count(cur, 'never_started')} prev={count(prev, 'never_started')} invert note="2 hours past, never started" />
          <Tile label={'"Did not come" reports'} value={count(cur, 'no_show_reports')} prev={count(prev, 'no_show_reports')} invert note="filed by a resident" />
        </Tiles>
      </Panel>
      <Panel title="Reviews and reports over time" sub={`By ${grain}`}>
        <TrendChart rows={rows} grain={grain} title="Reviews and reports" series={[{ key: 'reviews', label: 'Reviews' }, { key: 'reports', label: 'Reports' }]} />
      </Panel>
      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1fr) minmax(0,1fr) minmax(0,1fr)' }}>
        <Panel title="Ratings" sub="Average of the three scores, rounded">
          <BarRows rows={['5', '4', '3', '2', '1'].map((k) => ({ label: `${k} star${k === '1' ? '' : 's'}`, value: count(spread, k) }))} />
        </Panel>
        <Panel title="Reports by kind" sub="Filed in this period">
          <BarRows rows={Object.keys(REPORT_KIND).map((k) => ({ label: REPORT_KIND[k] ?? k, value: count(kinds, k) }))} />
        </Panel>
        <Panel title="How reports ended" sub="Resolved in this period">
          <BarRows rows={Object.keys(ACTION).filter((k) => k !== 'none' || count(actions, k) > 0).map((k) => ({ label: ACTION[k] ?? k, value: count(actions, k) }))} />
        </Panel>
      </div>
    </>
  );
}

function Workers({ cur, prev, extra, rows, grain }: P) {
  const now = obj(extra.now);
  const top = obj(extra.top);
  const dec = obj(cur.worker_decisions);
  const cov = list(extra.coverage);
  const phases = [...new Set(cov.map((c) => count(c, 'phase')))].sort((a, b) => a - b);
  const cats = [...new Set(cov.map((c) => str(c, 'category') ?? ''))];
  const cell = (cat: string, ph: number) => cov.find((c) => str(c, 'category') === cat && count(c, 'phase') === ph) ?? {};
  return (
    <>
      <Tiles>
        <Tile label="Registered" value={count(cur, 'workers_registered')} prev={count(prev, 'workers_registered')} />
        <Tile label="Applications sent" value={count(cur, 'workers_submitted')} prev={count(prev, 'workers_submitted')} />
        <Tile label="Newly approved" value={count(cur, 'workers_approved')} prev={count(prev, 'workers_approved')} note="first approval only" />
        <Tile label="Sent a quote" value={count(cur, 'workers_active')} prev={count(prev, 'workers_active')} note="active workers" />
        <Tile label="Completed a job" value={count(cur, 'workers_completing')} prev={count(prev, 'workers_completing')} />
        <Tile label="Suspensions" value={count(cur, 'suspensions')} prev={count(prev, 'suspensions')} invert />
      </Tiles>
      <Panel title="Workers right now" sub="Not for a period">
        <Tiles>
          <Tile label="Approved" value={count(now, 'workers_approved')} />
          <Tile label="Approved and active" value={count(now, 'workers_active')} />
          <Tile label="Suspended" value={count(now, 'workers_suspended')} />
          <Tile label="Waiting for review" value={count(now, 'workers_pending')} />
        </Tiles>
      </Panel>
      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1.4fr) minmax(0,1fr)' }}>
        <Panel title="Registered and approved" sub={`By ${grain}`}>
          <TrendChart rows={rows} grain={grain} title="Workers registered and approved" series={[{ key: 'workers_registered', label: 'Registered' }, { key: 'workers_approved', label: 'Approved' }]} />
        </Panel>
        <Panel title="Staff decisions on workers" sub="Each decision on its own day">
          <BarRows rows={[
            { label: 'Approved', value: count(dec, 'approve') },
            { label: 'Asked for changes', value: count(dec, 'ask_for_changes') },
            { label: 'Asked to visit HQ', value: count(dec, 'visit_hq') },
            { label: 'Rejected', value: count(dec, 'reject') },
          ]} />
        </Panel>
      </div>
      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1fr) minmax(0,1fr)' }}>
        <Panel title="Most jobs completed" sub="In this period · at least 10 jobs in all time">
          <TopTable rows={list(top.by_jobs)} cols={[{ k: 'jobs', l: 'Jobs' }, { k: 'jobs_all', l: 'All time' }, { k: 'rating', l: 'Rating' }]} empty="No worker with at least 10 completed jobs finished one in this period." />
        </Panel>
        <Panel title="Best rated" sub="All time · at least 5 reviews · weighted">
          <TopTable rows={list(top.by_rating)} cols={[{ k: 'rating', l: 'Rating' }, { k: 'reviews', l: 'Reviews' }, { k: 'score', l: 'Score' }]} empty="No active worker has 5 reviews yet." />
          <div className="mut" style={{ fontSize: 12.5 }}>Score = (reviews × rating + 10 × 3.5) ÷ (reviews + 10), so a few perfect reviews cannot beat a long good record. Suspended workers are not listed. For staff only.</div>
        </Panel>
      </div>
      <Panel title="Coverage" sub="Approved, active workers per trade and phase · jobs posted in the last 30 days">
        <div className="tw"><table className="tbl compact" style={{ minWidth: 0 }}>
          <thead><tr><th>Trade</th>{phases.map((ph) => <th key={ph} style={num0}>Phase {ph}</th>)}</tr></thead>
          <tbody>{cats.map((cat) => (
            <tr key={cat}><td className="b">{cat}</td>{phases.map((ph) => {
              const c = cell(cat, ph);
              const gap = count(c, 'workers') === 0 && count(c, 'jobs_30d') > 0;
              return (
                <td key={ph} style={{ ...num0, background: gap ? '#FADCDA' : undefined }} title={`${cat}, Phase ${ph}: ${count(c, 'workers')} workers, ${count(c, 'jobs_30d')} jobs in 30 days, ${count(c, 'unbooked_30d')} never booked`}>
                  <b>{count(c, 'workers')}</b> <span className="mut" style={{ fontSize: 12 }}>/ {count(c, 'jobs_30d')}</span>
                </td>
              );
            })}</tr>
          ))}</tbody>
        </table></div>
        <div className="mut" style={{ fontSize: 12.5 }}>Each cell: workers / jobs posted in the last 30 days. Red = jobs were posted but no worker covers that trade and phase.</div>
      </Panel>
    </>
  );
}

function TopTable({ rows, cols, empty }: { rows: J[]; cols: { k: string; l: string }[]; empty: string }) {
  if (rows.length === 0) return <div className="mut">{empty}</div>;
  return (
    <div className="tw"><table className="tbl compact" style={{ minWidth: 0 }}>
      <thead><tr><th>#</th><th>Worker</th>{cols.map((c) => <th key={c.k} style={num0}>{c.l}</th>)}</tr></thead>
      <tbody>{rows.map((r, i) => (
        <tr key={str(r, 'id') ?? i}>
          <td>{i + 1}</td>
          <td><Link className="lnk" href={`/workers/${str(r, 'id')}`} prefetch={false}>{str(r, 'name') ?? 'Worker'}</Link>{str(r, 'code') ? <span className="mut" style={{ fontSize: 12 }}> · {str(r, 'code')}</span> : null}</td>
          {cols.map((c) => { const v = num(r, c.k); return <td key={c.k} style={num0}>{v === null ? '–' : c.k === 'rating' ? v.toFixed(2) : c.k === 'score' ? v.toFixed(2) : fmtNum(v)}</td>; })}
        </tr>
      ))}</tbody>
    </table></div>
  );
}

function Residents({ cur, prev, extra, rows, grain }: P) {
  const now = obj(extra.now);
  const posting = count(cur, 'posting_residents');
  const returning = count(cur, 'returning_residents');
  return (
    <>
      <Tiles>
        <Tile label="Registered" value={count(cur, 'residents_registered')} prev={count(prev, 'residents_registered')} />
        <Tile label="Applications sent" value={count(cur, 'residents_submitted')} prev={count(prev, 'residents_submitted')} />
        <Tile label="Newly approved" value={count(cur, 'residents_approved')} prev={count(prev, 'residents_approved')} note="first approval only" />
        <Tile label="Posted a job" value={posting} prev={count(prev, 'posting_residents')} />
        <Tile label="Returning" value={returning} prev={count(prev, 'returning_residents')} note={`${pct(returning, posting)} had posted before`} />
        <Tile label="First-time posters" value={posting - returning} prev={count(prev, 'posting_residents') - count(prev, 'returning_residents')} />
        <Tile label="Jobs per posting resident" value={null} text={posting ? (count(cur, 'jobs_posted') / posting).toFixed(1) : '–'} />
      </Tiles>
      <Panel title="Residents right now" sub="Not for a period">
        <Tiles>
          <Tile label="Approved" value={count(now, 'residents_approved')} />
          <Tile label="Waiting for review" value={count(now, 'residents_pending')} />
        </Tiles>
      </Panel>
      <Panel title="Registered and approved" sub={`By ${grain}`}>
        <TrendChart rows={rows} grain={grain} title="Residents registered and approved" series={[{ key: 'residents_registered', label: 'Registered' }, { key: 'residents_approved', label: 'Approved' }]} />
      </Panel>
    </>
  );
}

function Staff({ cur, prev, extra }: P) {
  const staff = list(cur.staff);
  const times = obj(cur.times);
  const pending = obj(extra.pending);
  const used = STAFF_COLS.filter((c) => staff.some((s) => count(s, 'counts', c.key) > 0));
  const kinds = [
    { k: 'verification', l: 'Application, from sending to decision' },
    { k: 'cancellation', l: 'Cancellation request' },
    { k: 'report', l: 'Report, from filed to resolved' },
    { k: 'payment', l: 'Dues payment, from sent to decided' },
  ];
  const waits = [
    { k: 'worker_applications', l: 'Worker applications' },
    { k: 'resident_applications', l: 'Resident applications' },
    { k: 'cancellations', l: 'Cancellation requests' },
    { k: 'reports', l: 'Open reports' },
    { k: 'payments', l: 'Dues payments' },
  ];
  return (
    <>
      <div className="note g" role="note">For staff planning only. The table is in name order and is not a ranking.</div>
      <Tiles>
        <Tile label="Staff actions" value={count(cur, 'total')} prev={count(prev, 'total')} />
        {kinds.slice(0, 3).map((k) => (
          <Tile key={k.k} label={`${k.l.split(',')[0]}: median`} value={null} text={duration(num(times, k.k, 'median'))} note={`average ${duration(num(times, k.k, 'avg'))} · ${count(times, k.k, 'n')} measured`} />
        ))}
      </Tiles>
      <Panel title="Work done per staff member" sub="In this period">
        {staff.length === 0 ? <div className="mut">No staff actions in this period.</div> : (
          <div className="tw"><table className="tbl compact">
            <thead><tr><th>Staff</th>{used.map((c) => <th key={c.key} style={num0}>{c.label}</th>)}<th style={num0}>Total</th><th style={num0}>Applications, median</th><th style={num0}>Reports, median</th></tr></thead>
            <tbody>{staff.map((s, i) => (
              <tr key={str(s, 'id') ?? i}>
                <td className="b">{str(s, 'name') ?? 'Former staff'}</td>
                {used.map((c) => <td key={c.key} style={num0}>{count(s, 'counts', c.key)}</td>)}
                <td style={num0}><b>{count(s, 'total')}</b></td>
                <td style={num0}>{duration(num(s, 'times', 'verification', 'median'))}</td>
                <td style={num0}>{duration(num(s, 'times', 'report', 'median'))}</td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
      </Panel>
      <div className="split" style={{ gridTemplateColumns: 'minmax(0,1fr) minmax(0,1fr)' }}>
        <Panel title="Response times" sub="All staff, this period">
          <div className="tw"><table className="tbl compact" style={{ minWidth: 0 }}>
            <thead><tr><th>What</th><th style={num0}>Median</th><th style={num0}>Average</th><th style={num0}>9 in 10 within</th><th style={num0}>Measured</th></tr></thead>
            <tbody>{kinds.map((k) => (
              <tr key={k.k}><td className="b">{k.l}</td><td style={num0}>{duration(num(times, k.k, 'median'))}</td><td style={num0}>{duration(num(times, k.k, 'avg'))}</td><td style={num0}>{duration(num(times, k.k, 'p90'))}</td><td style={num0}>{count(times, k.k, 'n')}</td></tr>
            ))}</tbody>
          </table></div>
        </Panel>
        <Panel title="Waiting now" sub="As of this moment">
          <div className="tw"><table className="tbl compact" style={{ minWidth: 0 }}>
            <thead><tr><th>Queue</th><th style={num0}>Waiting</th><th>Oldest since</th></tr></thead>
            <tbody>{waits.map((q) => (
              <tr key={q.k}><td className="b">{q.l}</td><td style={num0}>{count(pending, q.k, 'count')}</td><td>{str(pending, q.k, 'oldest') ? dateTime(str(pending, q.k, 'oldest')) : '–'}</td></tr>
            ))}</tbody>
          </table></div>
        </Panel>
      </div>
    </>
  );
}

