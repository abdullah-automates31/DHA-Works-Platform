// The Active tab holds every job that still needs the worker or is waiting. It is small by nature (a worker has a few at a
// time; open, interested and quoted jobs expire within a day), so it is loaded whole and sorted most urgent first, then shown
// ten cards at a time. "Show more" appears only when cards are really left, never because some OTHER tab has more rows.

export type ActivePage<T> = { jobs: T[]; rest: T[]; hasMore: boolean; consumed: number };

/** The first `count` cards of the sorted list; the others wait in `rest`. */
export function firstActivePage<T>(all: readonly T[], count: number): ActivePage<T> {
  const jobs = all.slice(0, count);
  const rest = all.slice(count);
  return { jobs, rest, hasMore: rest.length > 0, consumed: jobs.length };
}

/** Moves the next `size` cards from `rest` onto the screen. */
export function nextActivePage<T>(current: { jobs: readonly T[]; rest: readonly T[] }, size: number): ActivePage<T> {
  const jobs = [...current.jobs, ...current.rest.slice(0, size)];
  const rest = current.rest.slice(size);
  return { jobs, rest, hasMore: rest.length > 0, consumed: jobs.length };
}
