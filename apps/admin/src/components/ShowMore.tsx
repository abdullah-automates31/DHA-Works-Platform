'use client';

import { Children, useRef, useState, type ReactNode } from 'react';

import { SHOW_FIRST, visibleCount } from '@/features/dashboard/rules';

/**
 * Shows the first `first` rows of a list (5 by default) with a "Show all" button for the rest, and "Show less" to fold it back.
 * The rows are drawn on the server and passed in as children; this only decides how many of them are visible, so nothing
 * extra is fetched or exposed. Nothing is shown when the list is not longer than `first`.
 */
export function ShowMore({ children, first = SHOW_FIRST, noun = 'rows', divider = true }: { children: ReactNode; first?: number; noun?: string; divider?: boolean }) {
  const rows = Children.toArray(children);
  const [expanded, setExpanded] = useState(false);
  const ref = useRef<HTMLDivElement>(null);
  const count = visibleCount(rows.length, expanded, first);
  const hidden = rows.length - count;
  const canFold = expanded && rows.length > first;
  const toggle = () => {
    const next = !expanded;
    setExpanded(next);
    // Folding a long list leaves the page shorter than where the reader was: bring the list's own card back into view.
    if (!next) requestAnimationFrame(() => ref.current?.closest('.card')?.scrollIntoView({ block: 'nearest' }));
  };
  return (
    <>
      {rows.slice(0, count)}
      {hidden > 0 || canFold ? (
        <div ref={ref} className="row" style={{ justifyContent: 'center', padding: '14px 0 12px', borderTop: divider ? '1px solid var(--line)' : undefined }}>
          <button type="button" className="btn out sm" onClick={toggle} aria-expanded={expanded} aria-label={expanded ? `Show fewer ${noun}` : `Show all ${noun}, ${hidden} more`}>
            {expanded ? 'Show less' : `Show all (${hidden} more)`}
          </button>
        </div>
      ) : null}
    </>
  );
}
