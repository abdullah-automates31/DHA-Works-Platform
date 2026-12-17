// Charts for Analytics: server-rendered SVG, no chart library, no client JavaScript. Colours are the validated categorical
// slots 1 to 3 (dataviz reference palette); identity never rests on colour alone: a legend with the period total, the
// exact number on each bar, a hover title on every bucket and a table view under each chart. One axis only; a chart never
// mixes two units.
import { bucketLabel, chartValue, fmtNum, niceAxis, seriesTotals } from '@/features/analytics/rules';

export const SERIES_COLORS = ['#0B3A73', '#6F97C8', '#C77700'] as const;

type Row = { b: string } & Record<string, number | string | null>;
type Series = { key: string; label: string };

const W = 760;
const H = 250;
const PAD = { l: 52, r: 12, t: 22, b: 30 };

/**
 * Grouped bars of counts or rupees per bucket (day, week or month). Bars, not lines: each bucket is its own count and a
 * line between two days would suggest values that never happened. Every bar that has room carries its exact number;
 * the legend carries the total of the whole period (the sum of the bars), never one bucket's value.
 */
export function TrendChart({ rows, series, grain, title, money = false, note }: { rows: Row[]; series: Series[]; grain: string; title: string; money?: boolean; note?: string }) {
  const fmt = (n: number) => (money ? `Rs ${fmtNum(n)}` : fmtNum(n));
  const val = (r: Row, k: string) => chartValue(r[k]);
  const totals = seriesTotals(rows, series.map((s) => s.key));
  const { top: max, step } = niceAxis(Math.max(0, ...rows.flatMap((r) => series.map((s) => val(r, s.key)))));
  const iw = W - PAD.l - PAD.r;
  const ih = H - PAD.t - PAD.b;
  const slot = iw / Math.max(1, rows.length);
  const groupW = slot * 0.78;
  const barW = Math.max(1, groupW / Math.max(1, series.length) - (series.length > 1 ? 1.5 : 0));
  const bx = (i: number, si: number) => PAD.l + i * slot + (slot - groupW) / 2 + si * (groupW / Math.max(1, series.length));
  const y = (v: number) => PAD.t + ih - (v / max) * ih;
  const ticks = Array.from({ length: Math.round(max / step) + 1 }, (_, k) => k * step);
  const labelEvery = Math.max(1, Math.ceil(rows.length / 10));
  const empty = rows.every((r) => series.every((s) => val(r, s.key) === 0));
  // numbers on the bars only when every one of them fits its bar (about 6.5 px per character at 10.5 px): all or none,
  // so a bar without a number never looks like a bar without a value. Otherwise hover or the table gives each number.
  const widest = Math.max(1, ...rows.flatMap((r) => series.map((s) => fmtNum(val(r, s.key)).length)));
  const labelled = widest * 6.5 <= barW + 6;
  const fits = () => labelled;

  return (
    <figure className="chart" style={{ margin: 0 }}>
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={`${title}. ${series.map((s) => `${s.label}: ${fmt(totals[s.key] ?? 0)} in this period`).join('. ')}. The numbers for each ${grain} are in the table below.`} style={{ width: '100%', height: 'auto', display: 'block' }}>
        {ticks.map((t) => (
          <g key={t}>
            <line x1={PAD.l} x2={W - PAD.r} y1={y(t)} y2={y(t)} stroke="#E6ECF4" strokeWidth={1} />
            <text x={PAD.l - 8} y={y(t) + 4} textAnchor="end" fontSize={11} fill="#4B5B66">{money && t >= 1000 ? `${fmtNum(t / 1000)}k` : fmtNum(t)}</text>
          </g>
        ))}
        {rows.map((r, i) =>
          i % labelEvery === 0 ? (
            <text key={r.b} x={PAD.l + i * slot + slot / 2} y={H - 8} textAnchor="middle" fontSize={11} fill="#4B5B66">{bucketLabel(r.b, grain).replace('Week of ', '')}</text>
          ) : null,
        )}
        {series.map((s, si) =>
          rows.map((r, i) => {
            const v = val(r, s.key);
            if (v <= 0) return null;
            const top = y(v);
            return (
              <g key={`${s.key}-${r.b}`}>
                <rect x={bx(i, si)} y={top} width={barW} height={Math.max(1, PAD.t + ih - top)} rx={Math.min(3, barW / 3)} fill={SERIES_COLORS[si]} />
                {fits() ? (
                  <text x={bx(i, si) + barW / 2} y={top - 4} textAnchor="middle" fontSize={10.5} fontWeight={700} fill="#0A1F38">{fmtNum(v)}</text>
                ) : null}
              </g>
            );
          }),
        )}
        <line x1={PAD.l} x2={W - PAD.r} y1={PAD.t + ih} y2={PAD.t + ih} stroke="#B7C6D8" strokeWidth={1} />
        {/* hover: one column per bucket; its tooltip card (portal theme) is shown by CSS only (.ctip in admin.css) */}
        {rows.map((r, i) => {
          const head = bucketLabel(r.b, grain);
          const lines = series.map((s) => ({ s, v: fmt(val(r, s.key)) }));
          const tw = Math.max(head.length * 7.2, ...lines.map((l) => (l.s.label.length + l.v.length) * 6.8 + 34)) + 24;
          const th = 30 + lines.length * 18;
          const cx = PAD.l + i * slot + slot / 2;
          const tx = cx + 12 + tw <= W - 2 ? cx + 12 : Math.max(2, cx - 12 - tw);
          const ty = PAD.t + 2;
          return (
            <g key={`h-${r.b}`} className="ccol">
              <rect className="chl" x={PAD.l + i * slot} y={PAD.t} width={slot} height={ih} rx={4} />
              <g className="ctip" aria-hidden="true">
                <rect x={tx} y={ty} width={tw} height={th} rx={10} fill="#0B3A73" stroke="#A9CDF6" strokeOpacity={0.35} />
                <text x={tx + 12} y={ty + 19} fontSize={12} fontWeight={800} fontStyle="italic" fill="#FFFFFF">{head}</text>
                {lines.map((l, k) => (
                  <g key={l.s.key}>
                    <rect x={tx + 12} y={ty + 30 + k * 18} width={9} height={9} rx={2} fill={SERIES_COLORS[k]} stroke="#FFFFFF" strokeWidth={1.2} />
                    <text x={tx + 28} y={ty + 38.5 + k * 18} fontSize={11.5} fontWeight={600} fill="#CCD8E6">{l.s.label}</text>
                    <text x={tx + tw - 12} y={ty + 38.5 + k * 18} textAnchor="end" fontSize={11.5} fontWeight={800} fill="#FFFFFF">{l.v}</text>
                  </g>
                ))}
              </g>
            </g>
          );
        })}
        {empty ? <text x={PAD.l + iw / 2} y={PAD.t + ih / 2} textAnchor="middle" fontSize={13} fill="#4B5B66">Nothing in this period</text> : null}
      </svg>
      <figcaption className="row wrap" style={{ gap: '6px 18px', marginTop: 6 }}>
        {series.map((s, si) => (
          <span key={s.key} className="row" style={{ gap: 6, fontSize: 12.5, fontWeight: 700 }}>
            <span aria-hidden="true" style={{ width: 10, height: 10, borderRadius: 2, background: SERIES_COLORS[si] }} />
            {s.label}
            <span className="mut" style={{ fontWeight: 600 }}>{fmt(totals[s.key] ?? 0)} in this period</span>
          </span>
        ))}
      </figcaption>
      {note ? <div className="mut" style={{ fontSize: 12.5, marginTop: 4 }}>{note}</div> : null}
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
            <tfoot><tr><th>Total</th>{series.map((s) => <th key={s.key} style={{ textAlign: 'right', fontVariantNumeric: 'tabular-nums' }}>{fmt(totals[s.key] ?? 0)}</th>)}</tr></tfoot>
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
          <span className="b" style={{ width: 'min(150px, 34%)', flex: 'none', fontSize: 13, overflowWrap: 'anywhere' }}>{r.label}</span>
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
