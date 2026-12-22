'use client';

import { useCallback, useEffect, useRef } from 'react';
import type { ActionState } from '@/lib/action';

export const KEPT_EVENT = 'adm-kept-notice';
/** A form that goes away this soon after a success took its message with it. Later, the person has read it or moved on. */
export const HANDOVER_MS = 3000;

export type Success = { text: string; at: number; path: string };

/** The message to show elsewhere when a form is removed, or null when there is none or it was already on screen long enough. */
export function toKeep(last: Success | null, now: number, path: string): string | null {
  return last && last.path === path && now - last.at < HANDOVER_MS ? last.text : null;
}

/**
 * A success usually takes its item off the list or closes the case, so the refreshed page has no form left to show "Approved. The worker
 * was told." Forms report their result here; when the form is removed right after a success, KeptNotice shows the message instead.
 */
export function useKeptNotice(): <T extends ActionState>(result: T) => T {
  const last = useRef<Success | null>(null);
  useEffect(() => () => {
    const text = toKeep(last.current, Date.now(), window.location.pathname);
    last.current = null;
    if (text) window.dispatchEvent(new CustomEvent(KEPT_EVENT, { detail: text }));
  }, []);
  return useCallback((result) => {
    last.current = result.ok ? { text: result.ok, at: Date.now(), path: window.location.pathname } : null;
    return result;
  }, []);
}
