'use client';

import { useLinkStatus } from 'next/link';

/**
 * Put this inside a <Link>: from the click until the new page is there, it leaves a marker (.lp) in that link. portal.css uses
 * the marker to highlight the clicked link and to show that the content is loading, at once and without waiting for the server
 * (a round trip takes 0.3 to 0.5 seconds, and nothing moved during it: owner, 22 Dec).
 */
export function LinkPending() {
  const { pending } = useLinkStatus();
  return pending ? <span className="lp" aria-hidden="true" /> : null;
}
