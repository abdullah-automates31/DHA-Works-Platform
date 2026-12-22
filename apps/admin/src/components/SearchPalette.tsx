'use client';

import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useId, useRef, useState, type KeyboardEvent } from 'react';
import { quickSearchAction } from '@/features/search/actions';
import {
  DEBOUNCE_MS, flatten, hrefFor, isShortcut, localPhone, moveActive, newestSearch, NO_RESULTS, quickQuery, QUICK_MIN,
  type QuickItem, type QuickResults,
} from '@/features/search/palette';
import { buildHref, jobStatus } from '@/lib/format';
import { Icon, ICONS } from './ui';

type Phase = 'idle' | 'loading' | 'done' | 'error';

/**
 * Ctrl+K / Cmd+K quick search (owner, 16 Dec), keyboard only (the sidebar Search button was removed 17 Dec). Jobs by code or title,
 * workers and residents by name, code or phone; the database searches (staff only, 5 per group, never CNIC).
 * Typing waits 250 ms before it asks; arrow keys move, Enter opens, Esc closes. "DW-2870" then Enter opens that job.
 */
export function SearchPalette() {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [text, setText] = useState('');
  const [phase, setPhase] = useState<Phase>('idle');
  const [results, setResults] = useState<QuickResults>(NO_RESULTS);
  const [active, setActive] = useState(-1);
  const input = useRef<HTMLInputElement>(null);
  const opener = useRef<HTMLElement | null>(null);
  const [searcher] = useState(() => newestSearch(quickSearchAction));
  const entering = useRef<string | null>(null);
  const shownFor = useRef('');
  const listId = useId();
  const items = flatten(results);

  const close = useCallback(() => {
    searcher.cancel(); // Esc after Enter: do not open a page the person no longer wants
    setOpen(false);
    opener.current?.focus?.();
  }, [searcher]);

  const openPalette = useCallback(() => {
    opener.current = document.activeElement as HTMLElement | null;
    setOpen(true);
  }, []);

  // the shortcut works on every portal page
  useEffect(() => {
    const onKey = (e: globalThis.KeyboardEvent) => {
      if (isShortcut(e)) {
        e.preventDefault();
        if (open) input.current?.focus();
        else openPalette();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open, openPalette]);

  useEffect(() => {
    if (open) requestAnimationFrame(() => input.current?.select());
  }, [open]);

  const run = useCallback(async (raw: string): Promise<QuickItem[] | null> => {
    const q = quickQuery(raw);
    if (q.length < QUICK_MIN) {
      searcher.cancel();
      setResults(NO_RESULTS);
      setPhase('idle');
      setActive(-1);
      return [];
    }
    setPhase('loading');
    try {
      const res = await searcher.run(q);
      if (!res) return null; // a newer search was started, or the palette was closed
      if (!res.ok) {
        setPhase('error');
        return null;
      }
      setResults(res.results);
      shownFor.current = q;
      setActive(flatten(res.results).length ? 0 : -1);
      setPhase('done');
      return flatten(res.results);
    } catch {
      setPhase('error');
      return null;
    }
  }, [searcher]);

  // waits 250 ms after the last key before searching
  useEffect(() => {
    if (!open) return;
    const t = setTimeout(() => void run(text), DEBOUNCE_MS);
    return () => clearTimeout(t);
  }, [text, open, run]);

  const go = (item: QuickItem | undefined) => {
    if (!item) return;
    setOpen(false);
    setText('');
    setResults(NO_RESULTS);
    setPhase('idle');
    router.push(hrefFor(item));
  };

  const onKeyDown = async (e: KeyboardEvent<HTMLInputElement>) => {
    if (e.key === 'Tab') {
      e.preventDefault(); // focus stays in the search box while the dialog is open
    } else if (e.key === 'Escape') {
      e.preventDefault();
      close();
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      setActive((a) => moveActive(a, items.length, e.key === 'ArrowDown' ? 1 : -1));
    } else if (e.key === 'Enter') {
      e.preventDefault();
      // Enter right after typing (before the 250 ms pause ends) searches at once and opens the best match
      if (phase !== 'done' || shownFor.current !== quickQuery(text)) {
        const wanted = quickQuery(text);
        if (entering.current === wanted) return; // a second Enter while the first one is still searching
        entering.current = wanted;
        const fresh = await run(text);
        if (entering.current === wanted) entering.current = null;
        if (fresh && fresh.length) go(fresh[0]);
        return;
      }
      go(items[active] ?? items[0]);
    }
  };

  if (!open) return null; // no sidebar button (owner, 17 Dec): Ctrl+K / Cmd+K only

  const q = quickQuery(text);
  const optionId = (i: number) => `${listId}-o${i}`;
  const group = (title: string, list: QuickItem[], start: number) =>
    list.length ? (
      <div role="group" aria-label={title} className="cmdk-group">
        <div className="cmdk-gt">{title}</div>
        {list.map((item, n) => {
          const i = start + n;
          const on = i === active;
          return (
            <div
              key={`${item.kind}-${item.id}`}
              id={optionId(i)}
              role="option"
              aria-selected={on}
              className={`cmdk-item${on ? ' on' : ''}`}
              onMouseEnter={() => setActive(i)}
              onMouseDown={(e) => e.preventDefault()}
              onClick={() => go(item)}
            >
              {item.kind === 'job' ? (
                <>
                  <b className="cmdk-code">{item.code}</b>
                  <span className="cmdk-main">{item.title}</span>
                  <span className="cmdk-meta">{jobStatus(item.status).label}{item.phase ? ` · Phase ${item.phase}` : ''}</span>
                </>
              ) : (
                <>
                  {item.code ? <b className="cmdk-code">{item.code}</b> : null}
                  <span className="cmdk-main">{item.name}</span>
                  <span className="cmdk-meta">{localPhone(item.phone) ?? ''}</span>
                </>
              )}
            </div>
          );
        })}
      </div>
    ) : null;

  return (
    <>
      <div className="cmdk-back" onMouseDown={close} />
      <div className="cmdk" role="dialog" aria-modal="true" aria-label="Search jobs, workers and residents">
        <div className="cmdk-bar">
          <Icon>{ICONS.search}</Icon>
          <input
            ref={input}
            className="cmdk-in"
            value={text}
            onChange={(e) => setText(e.target.value)}
            onKeyDown={onKeyDown}
            aria-label="Search" placeholder="Job code, name, W- or R- code, or phone"
            maxLength={60}
            role="combobox"
            aria-expanded={items.length > 0}
            aria-controls={listId}
            aria-activedescendant={active >= 0 ? optionId(active) : undefined}
            aria-autocomplete="list"
            autoComplete="off"
            spellCheck={false}
          />
          <kbd className="cmdk-kbd">Esc</kbd>
        </div>
        <div className="cmdk-body" id={listId} role="listbox" aria-label="Results" aria-busy={phase === 'loading'}>
          {q.length < QUICK_MIN ? <p className="cmdk-note">Type at least 2 characters, for example DW-2870, W-2001 or 0332 1234567.</p> : null}
          {q.length >= QUICK_MIN && phase === 'loading' && items.length === 0 ? <p className="cmdk-note" role="status">Searching…</p> : null}
          {phase === 'error' ? <p className="cmdk-note err" role="alert">Search did not work. Check the connection and try again.</p> : null}
          {q.length >= QUICK_MIN && phase === 'done' && items.length === 0 ? <p className="cmdk-note" role="status">Nothing found for “{q}”.</p> : null}
          {phase !== 'error' && q.length >= QUICK_MIN ? (
            <>
              {group('Jobs', results.jobs, 0)}
              {group('Workers', results.workers, results.jobs.length)}
              {group('Residents', results.residents, results.jobs.length + results.workers.length)}
            </>
          ) : null}
        </div>
        <div className="cmdk-foot">
          <span><kbd className="cmdk-kbd">↑</kbd><kbd className="cmdk-kbd">↓</kbd> move</span>
          <span><kbd className="cmdk-kbd">Enter</kbd> open</span>
          {q.length >= QUICK_MIN ? (
            <a className="cmdk-all" href={buildHref('/search', { q })} onClick={(e) => { e.preventDefault(); setOpen(false); router.push(buildHref('/search', { q })); }}>
              All results
            </a>
          ) : null}
        </div>
      </div>
    </>
  );
}
