import Link from 'next/link';
import { ActionForm } from '@/components/FormKit';
import { CANCEL_REASON_TEXT, dateTime, jobStatus, phoneText, rupees, sentence, telHref } from '@/lib/format';
import { decideCancellationAction } from './actions';
import { CANCEL_JOB, CARRY_ON, CANCEL_REASON_LABEL, CARRY_ON_REASON_LABEL } from './cancellationRules';
import type { JobDetail } from './parse';

// Owner, 16 Dec: no dropdown. Staff first see the job, the customer, the worker, the visit time and why the
// cancellation was asked for, then pick one of two buttons, each with its own reason box (a reason is needed for both).

type Hidden = Record<string, string>;

/** Two side-by-side decisions: "Cancel job" (red) and "Job carries on", each with a required reason. */
export function CancelDecision({ hidden }: { hidden: Hidden }) {
  return (
    <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(260px, 1fr))', gap: 16 }}>
      <div className="col" style={{ gap: 8 }}>
        <ActionForm
          action={decideCancellationAction}
          hidden={{ ...hidden, decision: 'approve' }}
          submit={CANCEL_JOB}
          tone="red"
          fields={[{ name: 'note', kind: 'textarea', label: CANCEL_REASON_LABEL, required: true, maxLength: 500 }]}
        />
      </div>
      <div className="col" style={{ gap: 8 }}>
        <ActionForm
          action={decideCancellationAction}
          hidden={{ ...hidden, decision: 'decline' }}
          submit={CARRY_ON}
          fields={[{ name: 'note', kind: 'textarea', label: CARRY_ON_REASON_LABEL, required: true, maxLength: 500 }]}
        />
      </div>
    </div>
  );
}

function Person({ label, person, href }: { label: string; person: { name: string; phone: string | null } | null; href: string | null }) {
  const tel = person ? telHref(person.phone) : null;
  return (
    <div className="col" style={{ gap: 2 }}>
      <span className="mut b" style={{ fontSize: 12.5 }}>{label}</span>
      {person ? (
        <>
          {href ? <Link href={href} className="b" style={{ color: 'var(--g)', textDecoration: 'none' }}>{person.name}</Link> : <span className="b">{person.name}</span>}
          {tel ? <a href={tel} className="mut b" style={{ textDecoration: 'none' }}>{phoneText(person.phone)}</a> : <span className="mut">{phoneText(person.phone)}</span>}
        </>
      ) : (
        <span className="mut">Not known</span>
      )}
    </div>
  );
}

function Fact({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="col" style={{ gap: 2 }}>
      <span className="mut b" style={{ fontSize: 12.5 }}>{label}</span>
      {children}
    </div>
  );
}

/** Job, customer, worker and visit time, then why the cancellation was asked for. */
export function CancelFacts({
  detail,
  request,
}: {
  detail: JobDetail | null;
  request: { requesterName: string; requesterRole: string; reasonCode: string; details: string | null };
}) {
  const j = detail?.job;
  return (
    <div className="col" style={{ gap: 12 }}>
      {detail && j ? (
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))', gap: 16 }}>
          <Fact label="Job">
            <span className="b">{j.category || 'Job'}{j.phase ? ` · Phase ${j.phase}` : ''}</span>
            <span className="mut b">{detail.quote ? `Agreed price ${rupees(detail.quote.total)}` : jobStatus(j.status).label}</span>
          </Fact>
          <Person label="Customer" person={detail.resident} href={detail.resident ? `/users/${detail.resident.id}` : null} />
          <Person label="Worker" person={detail.worker} href={detail.worker ? `/users/${detail.worker.id}` : null} />
          <Fact label="Visit time">
            <span className="b">{j.scheduledStart ? dateTime(j.scheduledStart) : 'Not scheduled'}</span>
            {j.startedAt ? <span className="mut b">Started {dateTime(j.startedAt)}</span> : null}
          </Fact>
        </div>
      ) : (
        <span className="mut">The job details could not be loaded. Open the job to see them.</span>
      )}
      <div className="note y" style={{ flexDirection: 'column', gap: 4 }}>
        <span className="mut b" style={{ fontSize: 12.5 }}>Why they want to cancel</span>
        <span className="xb">{request.requesterName} ({sentence(request.requesterRole)}) · {CANCEL_REASON_TEXT[request.reasonCode] ?? sentence(request.reasonCode)}</span>
        {request.details ? <span>{request.details}</span> : <span className="mut">No extra details written.</span>}
      </div>
    </div>
  );
}
