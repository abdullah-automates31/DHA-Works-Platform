// Charts for Analytics: server-rendered SVG, no chart library, no client JavaScript. Colours are the validated categorical
// slots 1 to 3 (dataviz reference palette); identity never rests on colour alone: a legend, an end label per line, a hover
// title on every bucket and a table view under each chart. One axis only; a chart never mixes two units.
import { bucketLabel, fmtNum, niceAxis } from '@/features/analytics/rules';

export const SERIES_COLORS = ['#0B3A73', '#6F97C8', '#C77700'] as const;

type Row = { b: string } & Record<string, number | string | null>;
type Series = { key: string; label: string };

const W = 760;
const H = 240;
const PAD = { l: 52, r: 132, t: 14, b: 30 };

/** A line chart of counts or rupees per bucket (day, week or month). */
export function TrendChart({ rows, series, grain, title, money = false }: { rows: Row[]; series: Series[]; grain: string; title: string; money?: boolean }) {
  const fmt = (n: number) => (money ? `Rs ${fmtNum(n)}` : fmtNum(n));
  const val = (r: Row, k: string) => (typeof r[k] === 'number' ? (r[k] as number) : 0);
  const { top: max, step } = niceAxis(Math.max(0, ...rows.flatMap((r) => series.map((s) => val(r, s.key)))));
  const iw = W - PAD.l - PAD.r;
  const ih = H - PAD.t - PAD.b;
  const x = (i: number) => PAD.l + (rows.length <= 1 ? iw / 2 : (i * iw) / (rows.length - 1));
  const y = (v: number) => PAD.t + ih - (v / max) * ih;
  const ticks = Array.from({ length: Math.round(max / step) + 1 }, (_, k) => k * step);
  const labelEvery = Math.max(1, Math.ceil(rows.length / 8));
  const empty = rows.every((r) => series.every((s) => val(r, s.key) === 0));
  // end labels: one per series, pushed apart when they would collide
  const last = rows[rows.length - 1];
  const ends = series
    .map((s, i) => ({ s, i, y: last ? y(val(last, s.key)) : y(0) }))
    .sort((a, b) => a.y - b.y);
  ends.forEach((e, k) => {
    const before = ends[k - 1];
    if (before && e.y - before.y < 14) e.y = before.y + 14;
  });
  // ...then pulled back up so the lowest label never falls below the plot
  for (let k = ends.length - 1, floor = PAD.t + ih; k >= 0; k--) {
    const e = ends[k];
    if (!e) continue;
    if (e.y > floor) e.y = floor;
    floor = e.y - 14;
  }

  return (
    <figure className="chart" style={{ margin: 0 }}>
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={`${title}. The same numbers are in the table below.`} style={{ width: '100%', height: 'auto', display: 'block' }}>
        {ticks.map((t) => (
          <g key={t}>
            <line x1={PAD.l} x2={W - PAD.r} y1={y(t)} y2={y(t)} stroke="#E6ECF4" strokeWidth={1} />
            <text x={PAD.l - 8} y={y(t) + 4} textAnchor="end" fontSize={11} fill="#4B5B66">{money && t >= 1000 ? `${fmtNum(t / 1000)}k` : fmtNum(t)}</text>
          </g>
        ))}
        {rows.map((r, i) =>
          i % labelEvery === 0 ? (
            <text key={r.b} x={x(i)} y={H - 8} textAnchor="middle" fontSize={11} fill="#4B5B66">{bucketLabel(r.b, grain).replace('Week of ', '')}</text>
          ) : null,
        )}
        {series.map((s, si) => (
          <polyline key={s.key} fill="none" stroke={SERIES_COLORS[si]} strokeWidth={2} strokeLinejoin="round" strokeLinecap="round"
            points={rows.map((r, i) => `${x(i)},${y(val(r, s.key))}`).join(' ')} />
        ))}
        {rows.length <= 40
          ? series.map((s, si) =>
              rows.map((r, i) => <circle key={`${s.key}-${r.b}`} cx={x(i)} cy={y(val(r, s.key))} r={rows.length <= 14 ? 4 : 2.5} fill={SERIES_COLORS[si]} stroke="#fff" strokeWidth={2} />),
            )
          : null}
        {ends.map((e) => (
          <text key={e.s.key} x={W - PAD.r + 8} y={e.y + 4} fontSize={11.5} fontWeight={700} fill="#0A1F38">
            {e.s.label}: {last ? fmt(val(last, e.s.key)) : '0'}
          </text>
        ))}
        {/* hover: one invisible column per bucket with every series in its title */}
        {rows.map((r, i) => {
          const half = rows.length <= 1 ? iw / 2 : iw / (rows.length - 1) / 2;
          return (
            <rect key={`h-${r.b}`} x={x(i) - half} y={PAD.t} width={half * 2} height={ih} fill="transparent">
              <title>{`${bucketLabel(r.b, grain)}\n${series.map((s) => `${s.label}: ${fmt(val(r, s.key))}`).join('\n')}`}</title>
            </rect>
          );
        })}
        {empty ? <text x={PAD.l + iw / 2} y={PAD.t + ih / 2} textAnchor="middle" fontSize={13} fill="#4B5B66">Nothing in this period</text> : null}
      </svg>
      {series.length > 1 ? (
        <figcaption className="row wrap" style={{ gap: '6px 16px', marginTop: 6 }}>
          {series.map((s, si) => (
            <span key={s.key} className="row" style={{ gap: 6, fontSize: 12.5, fontWeight: 700 }}>
              <span aria-hidden="true" style={{ width: 14, height: 3, borderRadius: 2, background: SERIES_COLORS[si] }} />
              {s.label}
            </span>
          ))}
        </figcaption>
      ) : null}
      <details style={{ marginTop: 8 }}>
        <summary className="mut b" style={{ fontSize: 12.5, cursor: 'pointer' }}>Show as a table</summary>
        <div className="tw" style={{ marginTop: 8, maxHeight: 320, overflowY: 'auto' }}>
          <table className="tbl compact" style={{ minWidth: 0 }}>
            <thead><tr><th>{grain === 'month' ? 'Month' : grain === 'week' ? 'Week' : 'Day'}</th>{series.map((s) => <th key={s.key} style={{ textAlign: 'right' }}>{s.label}</th>)}</tr></thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.b}><td>{bucketLabel(r.b, grain)}</td>{series.map((s) => <td key={s.key} style={{ textAlign: 'right', fontVariantNumeric: 'tabular-nums' }}>{fmt(val(r, s.key))}</td>)}</tr>
              ))}
            </tbody>
          </table>
        </div>
      </details>
    </figure>
  );
}

/** Horizontal bars for a breakdown (one unit, one colour, the number at the tip). */
export function BarRows({ rows, unit }: { rows: { label: string; value: number; note?: string }[]; unit?: string }) {
  const max = Math.max(1, ...rows.map((r) => r.value));
  return (
    <div className="col" style={{ gap: 10 }}>
      {rows.map((r) => (
        <div key={r.label} className="row" style={{ gap: 12 }} title={`${r.label}: ${fmtNum(r.value)}${unit ? ` ${unit}` : ''}${r.note ? ` (${r.note})` : ''}`}>
          <span className="b" style={{ width: 150, flex: 'none', fontSize: 13 }}>{r.label}</span>
          <div className="fx" style={{ height: 10, borderRadius: 5, background: '#E9EEF6' }} aria-hidden="true">
            <div style={{ width: `${Math.round((r.value / max) * 100)}%`, minWidth: r.value > 0 ? 4 : 0, height: '100%', borderRadius: 5, background: SERIES_COLORS[0] }} />
          </div>
          <b style={{ width: 64, textAlign: 'right', fontVariantNumeric: 'tabular-nums' }}>{fmtNum(r.value)}</b>
          {r.note ? <span className="mut" style={{ width: 56, fontSize: 12.5 }}>{r.note}</span> : null}
        </div>
      ))}
    </div>
  );
}
