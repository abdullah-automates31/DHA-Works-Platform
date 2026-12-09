'use client';

import { useActionState } from 'react';
import type { ActionState } from '@/lib/action';
import { scheduleVisitAction } from './actions';

const initial: ActionState = {};

/** Schedule (or move) the HQ visit. The time is Karachi time; the server turns it into UTC (karachiInputToIso). */
export function VisitScheduleForm({ profileId, role, hasOpen }: { profileId: string; role: string; hasOpen: boolean }) {
  const [state, action, pending] = useActionState(scheduleVisitAction, initial);
  return (
    <form action={action} className="col" style={{ gap: 10 }}>
      <input type="hidden" name="profileId" value={profileId} />
      <input type="hidden" name="role" value={role} />
      <label className="fld">
        Day and time (Karachi)
        <input className="inp" type="datetime-local" name="when" required />
      </label>
      <label className="fld">
        Note for staff (optional)
        <textarea className="inp" name="note" maxLength={500} placeholder="For example: bring the original CNIC and police certificate." />
      </label>
      {state.error ? <div className="note red" role="alert" style={{ padding: '10px 12px', fontSize: 13 }}>{state.error}</div> : null}
      {state.ok ? <div className="note g" role="status" style={{ padding: '10px 12px', fontSize: 13 }}>{state.ok}</div> : null}
      <button type="submit" className={`btn soft${pending ? ' off' : ''}`} disabled={pending}>
        {pending ? 'Saving...' : hasOpen ? 'Move the visit' : 'Schedule the visit'}
      </button>
    </form>
  );
}
