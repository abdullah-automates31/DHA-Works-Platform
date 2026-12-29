'use client';

import { useState, type ReactNode } from 'react';

/** A fold that starts open or closed and then stays as it is, so the success message inside it is not hidden by the refresh. */
export function KeepOpen({ initial, children }: { initial: boolean; children: ReactNode }) {
  const [open] = useState(initial);
  return <details open={open}>{children}</details>;
}
