import { ClearAllBar, EmptyRow, LoadError, PagerBar, PillRow } from '@/components/ListBits';
import { ShowRows } from '@/components/ShowRows';
import { Chip } from '@/components/ui';
import { requireAdmin } from '@/lib/auth';
import { buildHref, dateTime, lastPage, PAGE_SIZE, pageNumber, sentence } from '@/lib/format';
import { parseClientErrors } from './parse';
import { daysLabel, ERROR_DAYS, errorKind, parseErrorApp, parseErrorDays } from './rules';

export type ErrorParams = { days?: string; app?: string; page?: string };

const APPS = { worker: 'Worker app', customer: 'Customer app' } as const;

/** Crash reports: errors the apps sent to our own database (migration 0126). Read-only; a person is shown by code and role only. */
export async function ErrorsView({ params }: { params: ErrorParams }) {
  const { supabase } = await requireAdmin();
  const days = parseErrorDays(params.days);
  const app = parseErrorApp(params.app);
  const page = pageNumber(params.page);

  const { data, error } = await supabase.rpc('admin_client_errors', { p_days: days, p_app: app ?? undefined, p_limit: PAGE_SIZE, p_offset: (page - 1) * PAGE_SIZE });
  const list = parseClientErrors(error ? null : data);
  const href = (over: Record<string, string | number | null>) => buildHref('/settings', { tab: 'errors', days, app, ...over });

  return (
    <div className="col" style={{ gap: 16 }}>
      <PillRow active={String(days)} pills={ERROR_DAYS.map((d) => ({ key: String(d), label: daysLabel(d), href: href({ days: d }) }))} />
      <PillRow active={app ?? 'all'} pills={[{ key: 'all', label: 'Both apps', href: href({ app: null }) }, ...(['worker', 'customer'] as const).map((k) => ({ key: k, label: APPS[k], href: href({ app: k }) }))]} />
      {!list ? <LoadError /> : (
        <>
          <div className="tw">
            <table className="tbl compact">
              <thead><tr><th>When</th><th>App and person</th><th style={{ width: '60%' }}>What happened</th></tr></thead>
              <tbody>
                {list.rows.length === 0 ? <EmptyRow cols={3} text={list.total > 0 ? 'Nothing on this page. Go back to the first page.' : 'No crash reports in this period.'} /> : null}
                <ShowRows cols={3} noun="crash reports">
                  {list.rows.map((r) => {
                    const kind = errorKind(r.kind);
                    return (
                      <tr key={r.id}>
                        <td style={{ whiteSpace: 'nowrap' }}><b>{dateTime(r.at)}</b></td>
                        <td>
                          {r.app === 'worker' || r.app === 'customer' ? APPS[r.app] : r.app}
                          <div className="mut" style={{ fontSize: 12.5 }}>{[r.version, r.platform, r.variant].filter(Boolean).join(' · ') || 'Version not sent'}</div>
                          <div className="mut" style={{ fontSize: 12.5 }}>{r.userCode ? `${r.userCode} · ${sentence(r.userRole)}` : 'Person not known'}</div>
                        </td>
                        <td style={{ overflowWrap: 'anywhere' }}>
                          <Chip tone={kind.tone}>{kind.state}</Chip>
                          <div className="b" style={{ marginTop: 6, display: '-webkit-box', WebkitLineClamp: 3, WebkitBoxOrient: 'vertical', overflow: 'hidden' }}>{r.message}</div>
                          {r.route ? <div className="mut" style={{ fontSize: 12.5 }}>Screen: {r.route}</div> : null}
                          {r.stack || r.message.length > 150 ? (
                            <details style={{ marginTop: 4 }}>
                              <summary style={{ cursor: 'pointer', fontSize: 12.5 }}>Technical details</summary>
                              <pre style={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere', fontSize: 12, maxHeight: 260, overflow: 'auto', margin: '6px 0 0' }}>{[r.message, r.stack].filter(Boolean).join('\n\n')}</pre>
                            </details>
                          ) : null}
                        </td>
                      </tr>
                    );
                  })}
                </ShowRows>
              </tbody>
            </table>
          </div>
          <PagerBar shown={list.rows.length} total={list.total} page={page} last={lastPage(list.total)} noun="crash reports" hrefFor={(p) => href({ page: p })} />
          <ClearAllBar active={app ? [APPS[app]] : []} href={buildHref('/settings', { tab: 'errors', days })} />
        </>
      )}
      <div className="mut" style={{ fontSize: 12.5 }}>Only people who are signed in can send a report, and only from app versions that support it. Reports are deleted after 90 days.</div>
    </div>
  );
}
