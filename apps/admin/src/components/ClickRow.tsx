'use client';

import { useRouter } from 'next/navigation';
import type { MouseEvent, ReactNode } from 'react';

// A table row that opens its page when any part of it is clicked (owner, 16 Dec). The row still holds a real <a> (the job
// code), so keyboard users tab to it and Enter opens it, and Ctrl/Cmd+click or a middle click on the code opens a new tab as
// usual. A click on the rest of the row does the same: plain click navigates, Ctrl/Cmd or middle click opens a new tab.
// Clicks on links, buttons or form controls inside the row, and text selection, are left alone.

const INTERACTIVE = 'a,button,input,select,textarea,label,summary';

export function ClickRow({ href, children }: { href: string; children: ReactNode }) {
  const router = useRouter();

  const open = (e: MouseEvent<HTMLTableRowElement>, newTab: boolean) => {
    if (e.defaultPrevented) return;
    if ((e.target as HTMLElement).closest(INTERACTIVE)) return;
    if (window.getSelection()?.toString()) return;
    if (newTab) window.open(href, '_blank', 'noopener');
    else router.push(href);
  };

  return (
    <tr
      className="clickrow"
      onClick={(e) => open(e, e.ctrlKey || e.metaKey)}
      onAuxClick={(e) => {
        if (e.button === 1) open(e, true);
      }}
    >
      {children}
    </tr>
  );
}
