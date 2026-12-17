'use client';

import { useActionState, useEffect, useRef, useState } from 'react';
import type { ActionState } from '@/lib/action';
import { DELETE_CATEGORY_HELP } from './rules';

type Action = (prev: ActionState, formData: FormData) => Promise<ActionState>;
const initial: ActionState = {};

/**
 * "Delete <category>": the red button only opens a confirmation. The dialog names the category, has Cancel and Delete,
 * locks both buttons while the request runs (no double submit, Esc and a click outside do nothing meanwhile) and shows a
 * refusal inside the dialog. A success leaves this page (the server action redirects to the list with a message), because the
 * row, and with it this component, no longer exists.
 */
export function DeleteCategoryButton({ action, id, name }: { action: Action; id: number; name: string }) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button type="button" className="btn sm red" onClick={() => setOpen(true)} aria-haspopup="dialog">{`Delete ${name}`}</button>
      {/* mounted only while open: every opening starts with a clean state (no old error) */}
      {open ? <ConfirmDialog action={action} id={id} name={name} onClose={() => setOpen(false)} /> : null}
    </>
  );
}

function ConfirmDialog({ action, id, name, onClose }: { action: Action; id: number; name: string; onClose: () => void }) {
  const [state, run, pending] = useActionState(action, initial);
  const dlg = useRef<HTMLDialogElement>(null);

  useEffect(() => {
    const d = dlg.current;
    if (d && !d.open) d.showModal();
    return () => d?.close();
  }, []);

  const titleId = `delcat-t-${id}`;
  const textId = `delcat-d-${id}`;
  return (
    <dialog
      ref={dlg}
      className="dlg"
      aria-labelledby={titleId}
      aria-describedby={textId}
      onCancel={(e) => { if (pending) e.preventDefault(); }} // Esc
      onClose={onClose}
      onClick={(e) => { if (e.target === dlg.current && !pending) dlg.current?.close(); }} // a click on the dark area
    >
      <form action={run} className="dlg-in">
        <input type="hidden" name="categoryId" value={String(id)} />
        <input type="hidden" name="name" value={name} />
        <h2 id={titleId} className="h2" style={{ overflowWrap: 'anywhere' }}>Delete “{name}”?</h2>
        <p id={textId} className="mut" style={{ margin: 0, fontSize: 14, lineHeight: 1.5 }}>{DELETE_CATEGORY_HELP}</p>
        {state.error ? <div className="note red" role="alert" style={{ padding: '10px 12px', fontSize: 13 }}>{state.error}</div> : null}
        <div className="dlg-act">
          <button type="button" className="btn out" onClick={() => dlg.current?.close()} disabled={pending} autoFocus>Cancel</button>
          <button type="submit" className={`btn red${pending ? ' off' : ''}`} disabled={pending}>{pending ? 'Deleting...' : 'Delete'}</button>
        </div>
      </form>
    </dialog>
  );
}
