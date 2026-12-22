import { Select } from '@/components/Select';
import Link from 'next/link';
import { ClearAllBar, EmptyRow, LoadError, PagerBar, PillRow, SearchBox, TabBar } from '@/components/ListBits';
import { ShowRows } from '@/components/ShowRows';
import { PortalFrame } from '@/components/PortalFrame';
import { Avatar, Chip } from '@/components/ui';
import { loadAvatarSrcs } from '@/lib/avatars';
import { requireAdmin } from '@/lib/auth';
import { buildHref, lastPage, pageNumber, phoneText, searchText } from '@/lib/format';
import { loadFilterOptions } from '../jobs/queries';
import { initials, phasesText } from '../verification/rules';
import { loadUserCounts, loadUsers, parseUserState, type UserState } from './queries';
import { ACCOUNT_LABEL, ACCOUNT_TONE, accountKind } from './rules';

type Params = { role?: string; state?: string; phase?: string; q?: string; page?: string };
const STATE_LABEL: Record<UserState, string> = { all: 'All', active: 'Active', suspended: 'Suspended', closed: 'Closed by worker', open_reports: 'With open reports' };

/** Users (A12): approved workers and residents, with their state. Suspend and reactivate live on the person's page. */
export async function UsersView({ params }: { params: Params }) {
  const { supabase, user } = await requireAdmin();
  const role = params.role === 'resident' ? 'resident' : 'worker';
  const state = parseUserState(params.state);
  const phase = typeof params.phase === 'string' && /^[1-8]$/.test(params.phase) ? Number(params.phase) : null;
  const q = searchText(params.q);
  const page = pageNumber(params.page);
  const isWorker = role === 'worker';

  const [counts, options, result] = await Promise.all([loadUserCounts(supabase), loadFilterOptions(supabase), loadUsers(supabase, { role, state, phase, q, page })]);
  const { rows, total } = result.list;
  const avatars = await loadAvatarSrcs(supabase, rows.map((r) => r.id));
  const activeFilters = [q ? `"${q}"` : null, state !== 'all' ? STATE_LABEL[state] : null, phase ? `Phase ${phase}` : null].filter((x): x is string => x !== null);
  const base = (over: Record<string, string | number | null>) => buildHref('/users', { role: isWorker ? null : 'resident', state: state === 'all' ? null : state, phase, q, ...over });

  return (
    <PortalFrame
      supabase={supabase}
      user={user}
      active="/users"
      title="Users"
      sub="Approved workers and residents. Suspend or reactivate accounts on a person's page; accounts a worker asked to close are marked Closed by worker."
      right={<SearchBox action="/users" q={q} placeholder="Search name, phone, CNIC or ID (W-2001)" keep={{ role: isWorker ? null : 'resident', state: state === 'all' ? null : state, phase: phase ? String(phase) : null }} />}
    >
      <TabBar
        active={role}
        tabs={[
          { key: 'worker', label: 'Workers', count: counts?.workers, href: buildHref('/users', { state: state === 'all' ? null : state, phase, q }) },
          { key: 'resident', label: 'Residents', count: counts?.residents, href: buildHref('/users', { role: 'resident', state: state === 'all' ? null : state, phase, q }) },
        ]}
      />
      <PillRow
        active={state}
        pills={(Object.keys(STATE_LABEL) as UserState[]).map((s) => ({ key: s, label: STATE_LABEL[s], href: base({ state: s === 'all' ? null : s, page: null }) }))}
        right={
          <form key={String(phase ?? '')} action="/users" method="get" className="row g8">
            {!isWorker ? <input type="hidden" name="role" value="resident" /> : null}
            {state !== 'all' ? <input type="hidden" name="state" value={state} /> : null}
            {q ? <input type="hidden" name="q" value={q} /> : null}
            <Select compact autoSubmit width={150} name="phase" ariaLabel="Phase" placeholder="All phases" allLabel="All phases" defaultValue={String(phase ?? '')} options={options.phases.map((p) => ({ value: String(p), label: `Phase ${p}` }))} />
          </form>
        }
      />
      {!result.ok ? <LoadError /> : null}

      <div className="tw">
        <table className="tbl">
          <thead>
            <tr>
              <th>{isWorker ? 'Worker' : 'Resident'}</th>
              {isWorker ? <><th>Category</th><th>Areas</th><th>Rating</th><th>Jobs done</th></> : <><th>Phases</th><th>Jobs posted</th></>}
              <th>Reports</th><th>Status</th><th />
            </tr>
          </thead>
          <tbody>
            {rows.length === 0 ? <EmptyRow failed={!result.ok} cols={isWorker ? 8 : 6} text={q || state !== 'all' || phase ? 'Nobody matches these filters.' : 'No approved users yet.'} /> : null}
            <ShowRows cols={isWorker ? 8 : 6} noun="people">
            {rows.map((r) => (
              <tr key={r.id}>
                <td>
                  <div className="row">
                    <Avatar initials={initials(r.name)} seed={r.id} src={avatars[r.id]} />
                    <div><div className="xb">{r.name}</div><div className="mut" style={{ fontSize: 12.5 }}>{[r.code, phoneText(r.phone)].filter(Boolean).join(" · ")}</div></div>
                  </div>
                </td>
                {isWorker ? (
                  <>
                    <td>{r.categories ?? '-'}</td>
                    <td>{phasesText(r.phases)}</td>
                    <td><b>{r.ratingCount > 0 && r.ratingAvg !== null ? r.ratingAvg.toFixed(1) : '-'}</b></td>
                    <td>{r.jobsCount}</td>
                  </>
                ) : (
                  <>
                    <td>{phasesText(r.phases)}</td>
                    <td>{r.jobsCount}</td>
                  </>
                )}
                <td>{r.openReports > 0 ? <Chip tone="wait">{r.openReports} open</Chip> : <span className="mut">None</span>}</td>
                <td><Chip tone={ACCOUNT_TONE[accountKind(r.accountStatus, r.closedAt)]}>{ACCOUNT_LABEL[accountKind(r.accountStatus, r.closedAt)]}</Chip></td>
                <td style={{ textAlign: 'right' }}><Link className="btn out sm" href={`/users/${r.id}`}>View</Link></td>
              </tr>
            ))}
            </ShowRows>
          </tbody>
        </table>
      </div>
      <PagerBar failed={!result.ok} shown={rows.length} total={total} page={page} last={lastPage(total)} noun={isWorker ? 'workers' : 'residents'} hrefFor={(p) => base({ page: p })} />
      <ClearAllBar active={activeFilters} href={buildHref('/users', { role: isWorker ? null : 'resident' })} />
    </PortalFrame>
  );
}
