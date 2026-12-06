'use client';

import { Children, useRef, useState, type ReactNode } from 'react';

import { LIST_FIRST, showRowsLabel, visibleRowCount } from '@/lib/showRows';

/**
 * The first 10 rows of a list with "Show all" for the rest of the page and "Show less" to fold it back (owner, 6 Dec 2026).
 * The rows are drawn on the server and passed in as children; this only decides how many are visible, so nothing extra is
 * fetched. Inside a table body pass `cols` (the button then sits in its own full-width row); for cards leave it out.
 * Opening again after a new page, tab, search or filter starts folded.
 */
export function ShowRows({ children, cols, noun = 'rows', first = LIST_FIRST }: { children: ReactNode; cols?: number; noun?: string; first?: number }) {
  const rows = Children.toArray(children);
  const signature = `${rows.length}:${rows.map((r) => (typeof r === 'object' && r !== null && 'key' in r ? String(r.key) : '')).join('|')}`;
  const [expanded, setExpanded] = useState(false);
  const [seen, setSeen] = useState(signature);
  const ref = useRef<HTMLElement>(null);
  // A different page of rows (next page, other tab, new search) starts folded again.
  if (seen !== signature) {
    setSeen(signature);
    setExpanded(false);
  }
  const count = visibleRowCount(rows.length, expanded, first);
  const label = showRowsLabel(rows.length, expanded, first);
  const hidden = rows.length - count;
  const toggle = () => {
    const next = !expanded;
    setExpanded(next);
    // Folding leaves the page shorter than where the reader was: bring the top of the list back into view.
    if (!next) requestAnimationFrame(() => ref.current?.closest('.tw, .card')?.scrollIntoView({ block: 'nearest' }));
  };
  const button = label ? (
    <button type="button" className="btn out sm" onClick={toggle} aria-expanded={expanded} aria-label={expanded ? `Show fewer ${noun}` : `Show all ${noun}, ${hidden} more`}>
      {label}
    </button>
  ) : null;
  return (
    <>
      {rows.slice(0, count)}
      {button ? (
        cols ? (
          <tr ref={ref as React.RefObject<HTMLTableRowElement>}>
            <td colSpan={cols} style={{ textAlign: 'center', padding: '14px 0 12px' }}>{button}</td>
          </tr>
        ) : (
          <div ref={ref as React.RefObject<HTMLDivElement>} className="row" style={{ justifyContent: 'center', padding: '14px 0 12px' }}>{button}</div>
        )
      ) : null}
    </>
  );
}
