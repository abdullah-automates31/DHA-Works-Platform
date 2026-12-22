'use client';

import { useActionState, useEffect, useRef } from 'react';
import type { ActionState } from '@/lib/action';
import { useKeptNotice } from './handover';

/** Puts what was sent back into the form: text boxes, dates and switches. Hidden fields belong to the page and are left alone. */
export function restoreForm(form: HTMLFormElement | null, sent: FormData) {
  if (!form) return;
  for (const el of Array.from(form.elements)) {
    if (el instanceof HTMLInputElement && (el.type === 'checkbox' || el.type === 'radio')) {
      if (el.name) el.checked = sent.getAll(el.name).includes(el.value);
    } else if ((el instanceof HTMLInputElement && el.type !== 'hidden') || el instanceof HTMLTextAreaElement) {
      const v = el.name ? sent.get(el.name) : null;
      if (typeof v === 'string') el.value = v;
    }
  }
}

/**
 * useActionState for a hand-written form that must not lose its text. React clears such a form after every action, even one that was
 * refused, so a refusal puts the typed values back. (ActionForm in FormKit does this for the generic forms.) Use the returned ref on the form.
 */
export function useKeepTyped(action: (prev: ActionState, formData: FormData) => Promise<ActionState>) {
  const ref = useRef<HTMLFormElement>(null);
  const sent = useRef<FormData | null>(null);
  const keep = useKeptNotice();
  const [state, run, pending] = useActionState(async (prev: ActionState, formData: FormData) => {
    sent.current = formData;
    const result = await action(prev, formData);
    if (!result.error) sent.current = null;
    return keep(result);
  }, {} as ActionState);

  useEffect(() => {
    const values = sent.current;
    if (!state.error || !values) return;
    const t = setTimeout(() => restoreForm(ref.current, values), 0);
    return () => clearTimeout(t);
  }, [state]);

  return { ref, state, run, pending };
}
