// Small pieces of the Analytics pages: a stat tile with its change against the previous period, a section card and the
// development-data banner.
import type { ReactNode } from 'react';
import { change, fmtNum } from '@/features/analytics/rules';

const DIR = { up: '#0F4F31', down: '#99191A', flat: '#5D6E64', none: '#5D6E64' } as const;

export function Tile({ label, value, prev, money, suffix, note, invert, text }: {
  label: string;
  value: number | null;
  prev?: number | null;
  money?: boolean;
  suffix?: string;
  note?: string;
  /** a rise is bad news (cancellations, reports): the arrow keeps its direction, only the colour flips */
  invert?: boolean;
  /** a ready-made value (a rate or a duration) instead of a number */
  text?: string;
}) {
  const shown = text ?? (value === null ? '–' : `${money ? 'Rs ' : ''}${fmtNum(value)}${suffix ?? ''}`);
  const c = prev === undefined ? null : change(value, prev);
  const tone = c ? (invert && (c.dir === 'up' || c.dir === 'down') ? (c.dir === 'up' ? DIR.down : DIR.up) : DIR[c.dir]) : DIR.none;
  return (
    <div className="card stat" style={{ gap: 6 }}>
      <span>{label}</span>
      <b style={{ fontSize: 28 }}>{shown}</b>
      {c && c.text ? (
        <span style={{ color: tone, fontWeight: 700, fontSize: 12.5 }}>
          {c.dir === 'up' ? '▲ ' : c.dir === 'down' ? '▼ ' : ''}{c.text} <span className="mut" style={{ fontWeight: 600 }}>vs previous</span>
        </span>
      ) : null}
      {note ? <span className="mut" style={{ fontSize: 12.5, fontWeight: 600 }}>{note}</span> : null}
    </div>
  );
}

export function Panel({ title, sub, children, right }: { title: string; sub?: string; children: ReactNode; right?: ReactNode }) {
  return (
    <section className="card col" style={{ gap: 14 }}>
      <div className="row sb wrap" style={{ gap: 8 }}>
        <h2 className="h2" style={{ margin: 0 }}>{title}</h2>
        {right ?? (sub ? <span className="mut b" style={{ fontSize: 13 }}>{sub}</span> : null)}
      </div>
      {children}
    </section>
  );
}

export function DevBanner() {
  return (
    <div className="note y" role="note">
      <b>Development data.</b> This portal reads the DEV database: test jobs and fake people, not business results.
    </div>
  );
}

export function Tiles({ children }: { children: ReactNode }) {
  return <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(190px, 1fr))', gap: 16 }}>{children}</div>;
}
