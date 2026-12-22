'use client';

import { useKeepTyped } from '@/components/keepTyped';
import { saveSettingsAction } from './actions';

/** Helpline number and show/hide for each app, plus the report and review windows. Saved together with one button. */
export function HelplineForm({ number, customerEnabled, workerEnabled, reportDays, reviewDays }: { number: string; customerEnabled: boolean; workerEnabled: boolean; reportDays: number; reviewDays: number }) {
  const { ref, state, run, pending } = useKeepTyped(saveSettingsAction);
  // What this page shows as saved now. The database refuses the save if another admin has changed any of it since (migration 0132).
  const expected = JSON.stringify({ helpline_number: number, helpline_enabled: customerEnabled, helpline_worker_enabled: workerEnabled, report_window_days: reportDays, review_window_days: reviewDays });
  return (
    <form ref={ref} action={run} className="col" style={{ gap: 20 }}>
      <input type="hidden" name="expected" value={expected} />
      <section className="card col" style={{ gap: 14 }}>
        <div>
          <h2 className="h2">Helpline</h2>
          <div className="mut" style={{ fontSize: 13, marginTop: 4 }}>The number residents and workers can call from the Help screen and the unsafe buttons.</div>
        </div>
        <label className="fld" style={{ maxWidth: 320 }}>Helpline number
          <input className="inp" name="helplineNumber" defaultValue={number} placeholder="1092" maxLength={20} inputMode="tel" />
        </label>
        <label className="row g8" style={{ alignItems: 'flex-start', padding: '12px 14px', border: '1.5px solid #B7C6D8', borderRadius: 12, cursor: 'pointer' }}>
          <input type="checkbox" name="helplineCustomerEnabled" defaultChecked={customerEnabled} style={{ width: 18, height: 18, marginTop: 2, flex: 'none' }} />
          <span className="col" style={{ gap: 2 }}>
            <span className="xb" style={{ fontSize: 14 }}>Show the helpline number in the Customer app</span>
            <span className="mut" style={{ fontSize: 12.5, fontWeight: 500 }}>Keep this off until DHA has confirmed the number. Residents see it only while this is on.</span>
          </span>
        </label>
        <label className="row g8" style={{ alignItems: 'flex-start', padding: '12px 14px', border: '1.5px solid #B7C6D8', borderRadius: 12, cursor: 'pointer' }}>
          <input type="checkbox" name="helplineWorkerEnabled" defaultChecked={workerEnabled} style={{ width: 18, height: 18, marginTop: 2, flex: 'none' }} />
          <span className="col" style={{ gap: 2 }}>
            <span className="xb" style={{ fontSize: 14 }}>Show the helpline number in the Worker app</span>
            <span className="mut" style={{ fontSize: 12.5, fontWeight: 500 }}>Each app has its own switch, so the number can be shown in one app and kept hidden in the other.</span>
          </span>
        </label>
      </section>

      <section className="card col" style={{ gap: 14 }}>
        <div>
          <h2 className="h2">Time windows</h2>
          <div className="mut" style={{ fontSize: 13, marginTop: 4 }}>How long after a job is finished people can still act on it.</div>
        </div>
        <div className="grid2" style={{ gap: 16 }}>
          <label className="fld">Report a problem
            <span className="row g8"><input className="inp" name="reportDays" type="number" min={1} max={30} defaultValue={reportDays} required style={{ maxWidth: 110 }} /><span className="mut b">days after the job</span></span>
          </label>
          <label className="fld">Leave a review
            <span className="row g8"><input className="inp" name="reviewDays" type="number" min={1} max={30} defaultValue={reviewDays} required style={{ maxWidth: 110 }} /><span className="mut b">days after the job</span></span>
          </label>
        </div>
      </section>

      <div className="row wrap g8" style={{ alignItems: 'center' }}>
        <button type="submit" className={`btn${pending ? ' off' : ''}`} disabled={pending}>{pending ? 'Saving...' : 'Save changes'}</button>
        {state.error ? <div className="note red" role="alert" style={{ padding: '10px 12px', fontSize: 13 }}>{state.error}</div> : null}
        {state.ok ? <div className="note g" role="status" style={{ padding: '10px 12px', fontSize: 13 }}>{state.ok}</div> : null}
      </div>
    </form>
  );
}
