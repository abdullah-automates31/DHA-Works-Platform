import { AutoSubmitCheckbox } from '@/components/AutoSubmitCheckbox';
import { Select } from '@/components/Select';
import Link from 'next/link';
import { ClickRow } from '@/components/ClickRow';
import { PortalFrame } from '@/components/PortalFrame';
import { ShowRows } from '@/components/ShowRows';
import { ClearAllBar, EmptyRow, LoadError, PagerBar, PillRow, SearchBox } from '@/components/ListBits';
import { Chip } from '@/components/ui';
import { requireAdmin } from '@/lib/auth';
import { ago, buildHref, JOB_FILTERS, JOB_STAGES, jobStatus, lastPage, pageNumber, parseJobFilter, parseJobStage, rupees, searchText } from '@/lib/format';
import { parsePerson, parsePosted, personLabel } from './filters';
import { loadFilterOptions, loadJobCounts, loadJobs } from './queries';

type Params = { status?: string; stage?: string; phase?: string; cat?: string; today?: string; q?: string; page?: string; person?: string; posted?: string };

function smallInt(v: unknown, max: number): number | null {
  return typeof v === 'string' && /^[0-9]{1,4}$/.test(v) && Number(v) >= 1 && Number(v) <= max ? Number(v) : null;
}

/** All jobs (A10): status pills with counts, phase / category / today filters, the table and paging. */
export async function JobsView({ params }: { params: Params }) {
  const { supabase, user } = await requireAdmin();
  const status = parseJobFilter(params.status);
  // A grouped stage (from the dashboard, or the Scheduled / Cash collected pills); an exact status wins if both are given.
  const stage = status ? null : parseJobStage(params.stage);
  const phase = smallInt(params.phase, 8);
  const category = smallInt(params.cat, 1000);
  const today = params.today === '1';
  // From other pages (migration 0135): the jobs of one person, and the jobs posted in a dashboard period ("Posted today" wins).
  const person = parsePerson(params.person);
  const personId = person.kind === 'id' ? person.id : null;
  const posted = today ? null : parsePosted(params.posted);
  const q = searchText(params.q);
  const page = pageNumber(params.page);

  const [counts, options, result] = await Promise.all([loadJobCounts(supabase), loadFilterOptions(supabase), loadJobs(supabase, { status, stage, phase, category, today, q, page, person, posted: posted?.key })]);
  const { rows, total } = result.list;
  const base = (over: Record<string, string | number | null | false>) => buildHref('/jobs', { status, stage, phase, cat: category, today: today && '1', q, person: personId, posted: posted?.key, ...over });
  const personText = personLabel(person, result.personName, !result.ok);
  const chips = [
    personText ? { key: 'person', label: personText, href: base({ person: null, page: null }) } : null,
    posted ? { key: 'posted', label: posted.label, href: base({ posted: null, page: null }) } : null,
  ].filter((x) => x !== null);
  const activeFilters = [
    ...chips.map((c) => c.label),
    q ? `"${q}"` : null,
    status ? jobStatus(status).label : null,
    stage ? JOB_STAGES[stage] : null,
    phase ? `Phase ${phase}` : null,
    category ? (options.categories.find((c) => c.id === category)?.name ?? 'Category') : null,
    today ? 'Posted today' : null,
  ].filter((x): x is string => x !== null);
  const by = (s: string) => counts?.byStatus[s] ?? 0;
  // The numbers count every job, so they are left out while the list is about one person or one period, and when they did not load.
  const pill = (key: string, label: string, n: number) => ({ key, label: chips.length > 0 || !counts ? label : `${label} ${n}`, href: key === 'scheduled' || key === 'cash_collected' ? base({ status: null, stage: key, page: null }) : base({ status: key === 'all' ? null : key, stage: null, page: null }) });

  return (
    <PortalFrame
      supabase={supabase}
      user={user}
      active="/jobs"
      title="All jobs"
      sub="Every job from request to cash paid. Open one to see its full timeline."
      right={<SearchBox action="/jobs" q={q} placeholder="Search job ID, resident or worker" keep={{ status, stage, phase: phase ? String(phase) : null, cat: category ? String(category) : null, today: today ? '1' : null, person: personId, posted: posted?.key }} />}
    >
      <PillRow
        active={status ?? (stage === 'scheduled' || stage === 'cash_collected' ? stage : stage ? 'none' : 'all')}
        pills={[
          pill('all', 'All', counts?.total ?? 0),
          ...JOB_FILTERS.map((s) => pill(s, jobStatus(s).label, s === 'scheduled' ? by('scheduled') + by('accepted') : s === 'cash_collected' ? by('cash_collected') + by('reviewed') : by(s))),
        ]}
      />
      <form key={`${phase ?? ''}-${category ?? ''}-${today}`} action="/jobs" method="get" className="row wrap g8" style={{ alignItems: 'center' }}>
        {status ? <input type="hidden" name="status" value={status} /> : null}
        {stage ? <input type="hidden" name="stage" value={stage} /> : null}
        {q ? <input type="hidden" name="q" value={q} /> : null}
        {personId ? <input type="hidden" name="person" value={personId} /> : null}
        {posted ? <input type="hidden" name="posted" value={posted.key} /> : null}
        <Select compact autoSubmit width={150} name="phase" ariaLabel="Phase" placeholder="All phases" allLabel="All phases" defaultValue={String(phase ?? '')} options={options.phases.map((p) => ({ value: String(p), label: `Phase ${p}` }))} />
        <Select compact autoSubmit width={190} name="cat" ariaLabel="Category" placeholder="All categories" allLabel="All categories" defaultValue={String(category ?? '')} options={options.categories.map((c) => ({ value: String(c.id), label: c.name }))} />
        <AutoSubmitCheckbox name="today" value="1" defaultChecked={today} label="Posted today" />
        <span className="fx" />
        <Link className="pill" href="/jobs/cancellations">Cancellation requests{counts?.cancellationsPending ? ` ${counts.cancellationsPending}` : ''}</Link>
      </form>
      {chips.length > 0 ? (
        <div className="row wrap g8" role="group" aria-label="Showing only">
          {chips.map((c) => (
            <Link key={c.key} className="pill on" style={{ gap: 8 }} href={c.href} aria-label={`Remove the filter: ${c.label}`}>{c.label}<span aria-hidden="true">✕</span></Link>
          ))}
        </div>
      ) : null}
      {!result.ok ? <LoadError /> : null}

      <div className="tw jobs">
        <table className="tbl jobs">
          <thead>
            <tr><th>Job</th><th>Service</th><th>Resident</th><th>Worker</th><th>Area</th><th>Quote</th><th>Status</th><th>Updated</th><th>Flag</th></tr>
          </thead>
          <tbody>
            {rows.length === 0 ? <EmptyRow failed={!result.ok} cols={9} text={personText === 'Person not found' ? 'There is no worker or resident behind this link. Remove the filter to see all jobs.' : chips.length > 0 || q || status || stage || phase || category || today ? 'No job matches these filters.' : total > 0 ? 'This page is past the last one. Use Previous.' : 'No jobs yet.'} /> : null}
            <ShowRows cols={9} noun="jobs">
            {rows.map((j) => {
              const st = jobStatus(j.status);
              return (
                <ClickRow key={j.id} href={`/jobs/${j.id}`}>
                  <td className="nw"><Link href={`/jobs/${j.id}`} className="xb" style={{ color: 'var(--g)', textDecoration: 'none' }}>{j.code}</Link></td>
                  <td>{j.title}</td>
                  <td>{j.residentName}</td>
                  <td>{j.workerName ?? <span className="mut">Nobody yet</span>}</td>
                  <td className="nw">Phase {j.phase}</td>
                  <td className="nw">{j.quoteTotal === null ? <span className="mut">No quote</span> : rupees(j.quoteTotal)}</td>
                  <td><Chip tone={st.tone}>{st.label}</Chip></td>
                  <td><b>{ago(j.updatedAt)}</b></td>
                  <td>
                    <div className="row g4 wrap">
                      {j.openReports > 0 ? <Chip tone="red">Report</Chip> : null}
                      {j.cancelPending ? <Chip tone="pur">Cancel request</Chip> : null}
                      {j.underReview ? <Chip tone="wait">Under review</Chip> : null}
                    </div>
                  </td>
                </ClickRow>
              );
            })}
            </ShowRows>
          </tbody>
        </table>
      </div>
      <PagerBar failed={!result.ok} shown={rows.length} total={total} page={page} last={lastPage(total)} noun="jobs" hrefFor={(p) => base({ page: p })} />
      <ClearAllBar active={activeFilters} href="/jobs" />
    </PortalFrame>
  );
}
