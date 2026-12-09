import Link from 'next/link';
import { PortalFrame } from '@/components/PortalFrame';
import { PrintButton } from '@/components/PrintButton';
import { DevBanner } from '@/components/AnalyticsBits';
import { num, obj, str } from '@/features/analytics/parse';
import { change, fmtNum, isDevData, karachiMonth, monthTitle, parseMonth, shiftMonth } from '@/features/analytics/rules';
import { requireSession } from '@/lib/auth';
import { dateTime } from '@/lib/format';

export const metadata = { title: 'Monthly report' };

type Line = { key: string; label: string; kind: 'count' | 'money' | 'rate' | 'rating'; note?: string; invert?: boolean };
const LINES: Line[] = [
  { key: 'jobs_posted', label: 'Jobs posted', kind: 'count' },
  { key: 'jobs_completed', label: 'Jobs completed', kind: 'count', note: 'by the day they were completed' },
  { key: 'completion_rate', label: 'Completion rate', kind: 'rate', note: 'jobs posted this month that are completed so far' },
  { key: 'cancellation_rate', label: 'Cancellation rate', kind: 'rate', note: 'jobs posted this month that were cancelled', invert: true },
  { key: 'cancelled', label: 'Jobs cancelled', kind: 'count', note: 'by the day of cancellation', invert: true },
  { key: 'expired_unbooked', label: 'Expired, never booked', kind: 'count', invert: true },
  { key: 'closed_no_visit', label: 'Closed without a visit', kind: 'count', invert: true },
  { key: 'fees_accrued', label: 'DHA fees accrued', kind: 'money' },
  { key: 'fees_collected', label: 'DHA fees collected', kind: 'money', note: 'confirmed payments' },
  { key: 'fees_waived', label: 'DHA fees waived', kind: 'money' },
  { key: 'accepted_value', label: 'Estimated job value', kind: 'money', note: 'accepted quotes, not money paid' },
  { key: 'workers_approved', label: 'New approved workers', kind: 'count' },
  { key: 'residents_registered', label: 'New residents', kind: 'count', note: 'registered' },
  { key: 'residents_approved', label: 'Residents approved', kind: 'count' },
  { key: 'rating_avg', label: 'Average rating', kind: 'rating' },
  { key: 'reviews', label: 'Reviews', kind: 'count' },
  { key: 'reports_filed', label: 'Reports filed', kind: 'count', invert: true },
];

function show(v: number | null, kind: Line['kind']): string {
  if (v === null) return '–';
  if (kind === 'money') return `Rs ${fmtNum(v)}`;
  if (kind === 'rate') return `${v.toFixed(1)}%`;
  if (kind === 'rating') return `${v.toFixed(2)} / 5`;
  return fmtNum(v);
}

/** The printable monthly report (docs/ANALYTICS.md, Phase 4). Every number comes from the same database rules as Analytics. */
export default async function MonthlyReportPage({ searchParams }: { searchParams: Promise<{ month?: string }> }) {
  const sp = await searchParams;
  const month = parseMonth(sp.month);
  const { supabase, user } = await requireSession();
  const { data, error } = await supabase.rpc('admin_analytics_monthly', { p_month: month });
  const d = obj(error ? null : data);
  const cur = obj(d.current);
  const prev = obj(d.previous);
  const fees = obj(d.fees_now);
  const dev = isDevData(process.env.NEXT_PUBLIC_SUPABASE_URL);
  const before = shiftMonth(month, -1);
  const after = shiftMonth(month, 1);
  const canNext = after <= karachiMonth(new Date());

  return (
    <PortalFrame
      supabase={supabase}
      user={user}
      active="/analytics"
      title={`Monthly report · ${monthTitle(month)}`}
      sub={`DHA Works · Karachi time · compared with ${monthTitle(before)}`}
      back={{ href: '/analytics', label: 'Analytics' }}
      right={<PrintButton />}
    >
      {dev ? <DevBanner /> : null}
      <div className="row wrap g8 noprint">
        <Link className="btn out sm" href={`/analytics/monthly?month=${before}`} prefetch={false}>← {monthTitle(before)}</Link>
        {canNext ? <Link className="btn out sm" href={`/analytics/monthly?month=${after}`} prefetch={false}>{monthTitle(after)} →</Link> : null}
      </div>
      {error ? <div className="note red" role="alert">The report could not be loaded. Reload the page.</div> : (
        <section className="card col report" style={{ gap: 12 }}>
          {d.complete === false ? <div className="note y">This month is not over yet: the figures are up to now.</div> : null}
          <div className="tw"><table className="tbl compact" style={{ minWidth: 0 }}>
            <thead><tr><th>Figure</th><th style={{ textAlign: 'right' }}>{monthTitle(month)}</th><th style={{ textAlign: 'right' }}>{monthTitle(before)}</th><th style={{ textAlign: 'right' }}>Change</th></tr></thead>
            <tbody>{LINES.map((l) => {
              const c = num(cur, l.key);
              const p = num(prev, l.key);
              const ch = l.kind === 'rate' || l.kind === 'rating'
                ? (c === null || p === null ? '' : c === p ? 'No change' : `${c > p ? '+' : '−'}${Math.abs(c - p).toFixed(l.kind === 'rate' ? 1 : 2)}${l.kind === 'rate' ? ' points' : ''}`)
                : change(c, p).text;
              return (
                <tr key={l.key}>
                  <td><span className="b">{l.label}</span>{l.note ? <div className="mut" style={{ fontSize: 12 }}>{l.note}</div> : null}</td>
                  <td style={{ textAlign: 'right', fontVariantNumeric: 'tabular-nums' }}><b>{show(c, l.kind)}</b></td>
                  <td style={{ textAlign: 'right', fontVariantNumeric: 'tabular-nums' }}>{show(p, l.kind)}</td>
                  <td style={{ textAlign: 'right' }} className="mut b">{ch}</td>
                </tr>
              );
            })}</tbody>
          </table></div>
          <div className="mut" style={{ fontSize: 12.5 }}>
            DHA fees right now (not for the month): Rs {fmtNum(num(fees, 'outstanding') ?? 0)} outstanding, Rs {fmtNum(num(fees, 'awaiting') ?? 0)} awaiting confirmation.
            Fees accrued, collected and waived are separate figures and are never added together. Completion and cancellation rates are for the jobs posted in the month, as they stand now.
          </div>
          <div className="mut" style={{ fontSize: 12.5 }}>Prepared {dateTime(str(d, 'as_of'))}{dev ? ' · DEVELOPMENT DATA, not business results' : ''}.</div>
        </section>
      )}
    </PortalFrame>
  );
}
