import Link from 'next/link';
import { LoadError, PagerBar, PillRow } from '@/components/ListBits';
import { ShowRows } from '@/components/ShowRows';
import { PortalFrame } from '@/components/PortalFrame';
import { Chip } from '@/components/ui';
import { requireAdmin } from '@/lib/auth';
import { ago, buildHref, jobStatus, lastPage, pageNumber, sentence } from '@/lib/format';
import { Icon, ICONS } from '@/components/ui';
import { CancelDecision, CancelFacts } from './CancelDecision';
import { doneText, noteCaption, parseDone, safeJobCode } from './cancellationRules';
import { loadCancellations, loadJobDetail } from './queries';

/** Cancellation requests: after a job is accepted neither side cancels alone, staff decide here (Phase 2 of the portal). */
export async function CancellationsView({ params }: { params: { show?: string; page?: string; done?: string; job?: string } }) {
  const { supabase, user } = await requireAdmin();
  const show = params.show === 'all' ? 'all' : 'pending';
  const page = pageNumber(params.page);
  const result = await loadCancellations(supabase, show, page);
  const { rows, total } = result.list;
  const done = parseDone(params.done);
  // Waiting requests show the job, customer, worker and visit time (owner, 16 Dec): one read-only staff call per job, at most a page of them.
  const details = new Map(
    await Promise.all(rows.filter((r) => r.status === 'pending').map(async (r) => [r.id, await loadJobDetail(supabase, r.jobId).catch(() => null)] as const)),
  );

  return (
    <PortalFrame supabase={supabase} user={user} active="/jobs" title="Cancellation requests" sub="After a job is accepted, neither person can cancel alone. A staff member decides." back={{ href: '/jobs', label: 'Jobs' }}>
      <PillRow
        active={show}
        pills={[{ key: 'pending', label: 'Waiting', href: '/jobs/cancellations' }, { key: 'all', label: 'All requests', href: '/jobs/cancellations?show=all' }]}
      />
      {done ? <div className="note g" role="status"><Icon>{ICONS.check}</Icon>{doneText(done, safeJobCode(params.job))}</div> : null}
      {!result.ok ? <LoadError /> : null}
      {result.ok && rows.length === 0 ? <div className="card mut">{show === 'pending' ? 'No cancellation request is waiting.' : 'No cancellation requests yet.'}</div> : null}
      <ShowRows noun="requests">
      {rows.map((r) => {
        const st = jobStatus(r.jobStatus);
        return (
          <div key={r.id} className="card col">
            <div className="row sb wrap">
              <div className="row">
                <Link href={`/jobs/${r.jobId}`} className="xb" style={{ color: 'var(--g)', textDecoration: 'none', fontSize: 17 }}>{r.jobCode}</Link>
                <span className="b">{r.jobTitle}</span>
                <Chip tone={st.tone}>{st.label}</Chip>
              </div>
              <span className="mut b">{ago(r.createdAt)}</span>
            </div>
            <CancelFacts detail={details.get(r.id) ?? null} request={r} />
            {r.status === 'pending' ? (
              <CancelDecision hidden={{ requestId: r.id, jobId: r.jobId, back: 'list', jobCode: r.jobCode, show }} />
            ) : (
              <div className="col" style={{ gap: 6 }}>
                <div className="row g8"><Chip tone={r.status === 'approved' ? 'ok' : 'gray'}>{sentence(r.status)}</Chip>{r.decidedAt ? <span className="mut b" style={{ fontSize: 13 }}>{ago(r.decidedAt)}</span> : null}</div>
                {r.decisionNote ? <div className="note" style={{ flexDirection: 'column', gap: 2 }}><span className="mut b" style={{ fontSize: 12.5 }}>{noteCaption(r.status, r.requesterName)}</span><span>{r.decisionNote}</span></div> : null}
              </div>
            )}
          </div>
        );
      })}
      </ShowRows>
      <PagerBar failed={!result.ok} shown={rows.length} total={total} page={page} last={lastPage(total)} noun="requests" hrefFor={(p) => buildHref('/jobs/cancellations', { show: show === 'all' ? 'all' : null, page: p })} />
    </PortalFrame>
  );
}
