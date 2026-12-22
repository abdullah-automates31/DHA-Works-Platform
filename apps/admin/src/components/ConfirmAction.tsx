'use client';

import { useEffect, useId, useRef, useState } from 'react';
import type { ActionState } from '@/lib/action';
import { useKeepTyped } from './keepTyped';

type Action = (prev: ActionState, formData: FormData) => Promise<ActionState>;

export type ConfirmReason = { name: string; label: string; placeholder: string; minLength: number; maxLength: number };

/**
 * A red button that only opens a confirmation (owner, 19 Dec 2026). The dialog names what will happen, has Cancel and a red confirm button,
 * locks both while the request runs (no double submit; Esc and a click outside do nothing meanwhile), shows a refusal inside the dialog,
 * and can ask for a reason that is sent with the request. A success leaves the page through the server action's redirect (the row and this
 * component no longer exist afterwards), so the list shows a message. The dialog is mounted only while open: every opening starts clean.
 */
export function ConfirmAction({
  action, hidden, trigger, title, text, confirm, pending: pendingLabel, reason, dismiss = 'Cancel', small = true,
}: {
  action: Action;
  hidden: Record<string, string>;
  trigger: string;
  title: string;
  text: string;
  confirm: string;
  pending: string;
  reason?: ConfirmReason;
  dismiss?: string;
  small?: boolean;
}) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button type="button" className={`btn${small ? ' sm' : ''} red`} onClick={() => setOpen(true)} aria-haspopup="dialog">{trigger}</button>
      {open ? <Dialog action={action} hidden={hidden} title={title} text={text} confirm={confirm} pendingLabel={pendingLabel} reason={reason} dismiss={dismiss} onClose={() => setOpen(false)} /> : null}
    </>
  );
}

function Dialog({ action, hidden, title, text, confirm, pendingLabel, reason, dismiss, onClose }: {
  action: Action; hidden: Record<string, string>; title: string; text: string; confirm: string; pendingLabel: string; reason?: ConfirmReason; dismiss: string; onClose: () => void;
}) {
  const { ref: form, state, run, pending } = useKeepTyped(action);
  const dlg = useRef<HTMLDialogElement>(null);
  const id = useId();

  useEffect(() => {
    const d = dlg.current;
    if (d && !d.open) d.showModal();
    return () => d?.close();
  }, []);

  return (
    <dialog
      ref={dlg}
      className="dlg"
      aria-labelledby={`${id}-t`}
      aria-describedby={`${id}-d`}
      onCancel={(e) => { if (pending) e.preventDefault(); }} // Esc
      onClose={onClose}
      onClick={(e) => { if (e.target === dlg.current && !pending) dlg.current?.close(); }} // a click on the dark area
    >
      <form ref={form} action={run} className="dlg-in">
        {Object.entries(hidden).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
        <h2 id={`${id}-t`} className="h2" style={{ overflowWrap: 'anywhere' }}>{title}</h2>
        <p id={`${id}-d`} className="mut" style={{ margin: 0, fontSize: 14, lineHeight: 1.5 }}>{text}</p>
        {reason ? (
          <label className="col" style={{ gap: 6 }}>
            <span className="b" style={{ fontSize: 13 }}>{reason.label}</span>
            <input className="inp" name={reason.name} placeholder={reason.placeholder} required minLength={reason.minLength} maxLength={reason.maxLength} disabled={pending} autoComplete="off" autoFocus />
          </label>
        ) : null}
        {state.error ? <div className="note red" role="alert" style={{ padding: '10px 12px', fontSize: 13 }}>{state.error}</div> : null}
        <div className="dlg-act">
          <button type="button" className="btn out" onClick={() => dlg.current?.close()} disabled={pending} autoFocus={!reason}>{dismiss}</button>
          <button type="submit" className={`btn red${pending ? ' off' : ''}`} disabled={pending}>{pending ? pendingLabel : confirm}</button>
        </div>
      </form>
    </dialog>
  );
}
