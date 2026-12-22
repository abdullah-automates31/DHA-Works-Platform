'use client';

import { usePathname } from 'next/navigation';
import { useEffect, useState } from 'react';
import { KEPT_EVENT } from './handover';

const SHOWN_MS = 12_000;

/** The success message of a form that is no longer on the page (see useKeptNotice). Stays until closed, 12 seconds, or another page. */
export function KeptNotice() {
  const path = usePathname();
  const [notice, setNotice] = useState<{ text: string; path: string } | null>(null);

  useEffect(() => {
    const show = (e: Event) => setNotice({ text: String((e as CustomEvent).detail), path: window.location.pathname });
    window.addEventListener(KEPT_EVENT, show);
    return () => window.removeEventListener(KEPT_EVENT, show);
  }, []);
  useEffect(() => {
    if (!notice) return;
    const t = setTimeout(() => setNotice(null), SHOWN_MS);
    return () => clearTimeout(t);
  }, [notice]);

  const shown = notice && notice.path === path ? notice : null;
  // The live region is always there: screen readers only announce text that is added to one they already know.
  return (
    <div className="kept-wrap noprint" role="status">
      {shown ? (
        <div className="kept">
          <span>{shown.text}</span>
          <button type="button" onClick={() => setNotice(null)}>Close</button>
        </div>
      ) : null}
    </div>
  );
}
