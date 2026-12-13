'use client';

import { Children, useRef, useState, type ReactNode } from 'react';

import { SHOW_FIRST, visibleCount } from '@/features/dashboard/rules';

/**
 * Shows the first `first` rows of a list (5 by default) with a "Show all" button for the rest, and "Show less" to fold it back.
 * The rows are drawn on the server and passed in as children; this only decides how many of them are visible, so nothing
 * extra is fetched or exposed. Nothing is shown when the list is not longer than `first`.
 */
export function ShowMore({ children, first = SHOW_FIRST, noun = 'rows', divider = true, total, rest }: { children: ReactNode; first?: number; noun?: string; divider?: boolean; total?: number; rest?: ReactNode }) {
  const rows = Children.toArray(children);
  const [expanded, setExpanded] = useState(false);
  const ref = useRef<HTMLDivElement>(null);
  const count = visibleCount(rows.length, expanded, first);
  const hidden = rows.length - count;
  const canFold = expanded && rows.length > first;
  // With a total (the list holds only part of everything), one line says how many are shown, the button, and where the rest are.
  const all = total !== undefined && total > rows.length ? total : rows.length;
  const summary = total !== undefined && (hidden > 0 || canFold || all > rows.length);
  const toggle = () => {
    const next = !expanded;
    setExpanded(next);
    // Folding a long list leaves the page shorter than where the reader was: bring the list's own card back into view.
    if (!next) requestAnimationFrame(() => ref.current?.closest('.card')?.scrollIntoView({ block: 'nearest' }));
  };
  return (
    <>
      {rows.slice(0, count)}
      {summary ? (
        <div ref={ref} className="row wrap" style={{ gap: '8px 12px', padding: '12px 0', borderTop: divider ? '1px solid var(--line)' : undefined, fontSize: 13 }}>
          <span className="mut b">{count} of {all} shown</span>
          {hidden > 0 || canFold ? (
            <button type="button" className="btn out sm" onClick={toggle} aria-expanded={expanded} aria-label={expanded ? `Show fewer ${noun}` : `Show ${hidden} more ${noun}`}>
              {expanded ? 'Show less' : `Show ${hidden} more`}
            </button>
          ) : null}
          {all > rows.length && rest ? <span className="mut">{rest}</span> : null}
        </div>
      ) : hidden > 0 || canFold ? (
        <div ref={ref} className="row" style={{ justifyContent: 'center', padding: '12px 0', borderTop: divider ? '1px solid var(--line)' : undefined }}>
          <button type="button" className="btn out sm" onClick={toggle} aria-expanded={expanded} aria-label={expanded ? `Show fewer ${noun}` : `Show all ${noun}, ${hidden} more`}>
            {expanded ? 'Show less' : `Show all (${hidden} more)`}
          </button>
        </div>
      ) : null}
    </>
  );
}
