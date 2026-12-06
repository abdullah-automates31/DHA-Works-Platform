/** Every admin list shows this many rows first; "Show all" opens the rest of the page and "Show less" folds it back (owner, 6 Dec 2026). */
export const LIST_FIRST = 10;

/** How many rows are visible: all of them when opened, otherwise the first `first`; never more than the total, never negative. */
export function visibleRowCount(total: number, expanded: boolean, first: number = LIST_FIRST): number {
  const t = Math.max(0, Math.floor(total));
  return expanded ? t : Math.min(t, Math.max(0, Math.floor(first)));
}

/** The button text: how many rows are still hidden, or the way back. Null when the list is not longer than `first` (no button). */
export function showRowsLabel(total: number, expanded: boolean, first: number = LIST_FIRST): string | null {
  if (total <= first) return null;
  return expanded ? 'Show less' : `Show all (${total - first} more)`;
}
