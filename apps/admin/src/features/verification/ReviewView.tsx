import Link from 'next/link';
import { notFound } from 'next/navigation';
import { DocFile } from '@/components/DocFile';
import { ActionForm } from '@/components/FormKit';
import { PortalFrame } from '@/components/PortalFrame';
import { Avatar, Chip, Icon, ICONS } from '@/components/ui';
import { avatarSrc } from '@/lib/avatars';
import { requireAdmin } from '@/lib/auth';
import { dateOnly, dateTime } from '@/lib/format';
import { addNoteAction, recordVisitAction, reopenApprovedAction, reviewDocumentAction } from './actions';
import { DecisionForm } from './DecisionForm';
import { ReopenForm } from './ReopenForm';
import { isUuid, type Detail, type DetailDoc } from './parse';
import { loadDetail, signedUrls } from './queries';
import { DOC_LABEL, DOC_VERDICTS, docCheckChip, initials, phasesText, phoneText, statusChip, timeline, VISIT_OUTCOMES, visitStatusText, waitingText, type DocType, type Role } from './rules';
import { KeepOpen } from '@/components/KeepOpen';
import { VisitScheduleForm } from './VisitScheduleForm';

const WORKER_DOCS: DocType[] = ['cnic_front', 'cnic_back', 'police_cert', 'profile_photo'];
const RESIDENT_DOCS: DocType[] = ['cnic_front', 'cnic_back', 'utility_bill'];

function DocTile({ type, doc, urls, height, detail, open }: { type: DocType; doc: DetailDoc | undefined; urls: Record<string, string>; height: number; detail: Detail; open: boolean }) {
  const url = doc ? urls[doc.path] : undefined;
  const check = detail.docChecks.find((c) => c.type === type);
  const chip = doc ? docCheckChip(check) : null;
  return (
    <div className="col g8">
      {doc && url ? (
        <DocFile path={doc.path} url={url} label={DOC_LABEL[type]} height={height} />
      ) : (
        <div className="doc" style={{ height }}>{doc ? 'Could not load' : 'Not uploaded'}</div>
      )}
      <span className="b" style={{ fontSize: 13 }}>{DOC_LABEL[type]}</span>
      {doc?.uploadedAt ? <span className="mut" style={{ fontSize: 12 }}>Uploaded {dateTime(doc.uploadedAt)}</span> : null}
      {chip ? <span><Chip tone={chip.tone}>{chip.label}</Chip></span> : null}
      {check?.note && !check.stale ? <span className="mut" style={{ fontSize: 12.5 }}>{check.note}</span> : null}
      {check && check.by ? <span className="mut" style={{ fontSize: 11.5 }}>{check.by} · {dateTime(check.reviewedAt)}</span> : null}
      {doc && open ? (
        <details>
          <summary className="btn out sm" style={{ cursor: 'pointer' }}>{check ? 'Check again' : 'Check document'}</summary>
          <div style={{ marginTop: 8 }}>
            <ActionForm
              action={reviewDocumentAction}
              hidden={{ profileId: detail.id, role: detail.role, doc: type, uploadedAt: doc.uploadedAt ?? '', seen: check && !check.stale ? check.verdict : 'none' }}
              submit="Save check"
              tone="soft"
              full
              fields={[
                { name: 'verdict', kind: 'select', label: 'Result', required: true, options: DOC_VERDICTS.map((v) => ({ value: v.key, label: v.label })) },
                { name: 'note', kind: 'textarea', label: 'Note (needed for Invalid or a new upload)', maxLength: 500, rows: 2 },
              ]}
            />
          </div>
        </details>
      ) : null}
    </div>
  );
}

function submittedText(d: Detail): string {
  if (!d.submittedAt) return '';
  const when = dateTime(d.submittedAt);
  const open = d.status === 'pending' || d.status === 'visit_hq';
  return open ? `Applied ${when} · waiting ${waitingText(d.submittedAt)}` : `Last changed ${when}`;
}

function Kv({ rows }: { rows: [string, React.ReactNode][] }) {
  return (
    <dl className="kv" style={{ gridTemplateColumns: '170px auto', fontSize: 13.5, margin: 0, columnGap: 12, rowGap: 8 }}>
      {rows.map(([k, v]) => (
        <div key={k} style={{ display: 'contents' }}>
          <dt>{k}</dt>
          <dd>{v}</dd>
        </div>
      ))}
    </dl>
  );
}

/** The review screen for one worker (A04) or resident (A06). Opening it is written to the audit log by the database. */
export async function ReviewView({ role, id }: { role: Role; id: string }) {
  const { supabase, user } = await requireAdmin();
  if (!isUuid(id)) notFound();
  const detail = await loadDetail(supabase, id);
  if (!detail || detail.role !== role) notFound();
  const urls = await signedUrls(supabase, detail);
  const chip = statusChip(detail.status);
  const open = detail.status === 'pending' || detail.status === 'visit_hq';
  const types = role === 'worker' ? WORKER_DOCS : RESIDENT_DOCS;
  const docOf = (t: DocType) => detail.documents.find((x) => x.type === t);
  const w = detail.worker;
  const isWorker = role === 'worker';
  const noun = isWorker ? 'Worker' : 'Resident';
  // The photo they sent for verification, served through the cached picture route (no expiring link).
  const photoSrc = avatarSrc(docOf('profile_photo')?.path ?? detail.avatarPath);
  const openVisit = detail.hqVisits.find((v) => v.status === 'scheduled');
  const flagged = detail.docChecks.filter((c) => !c.stale && (c.verdict === 'invalid' || c.verdict === 'needs_resubmission'));
  // Only an application that is in Visit HQ needs its visit recorded first (0148).
  const visitBlocks = !!openVisit && detail.status === 'visit_hq';
  const blockers = [
    ...(detail.missing.length > 0 ? [`Missing: ${detail.missing.join(', ')}.`] : []),
    ...flagged.map((c) => `${DOC_LABEL[c.type]} is marked ${c.verdict === 'invalid' ? 'invalid' : 'as needing a new upload'}.`),
    ...(visitBlocks ? ['The HQ visit is not recorded yet.'] : []),
  ];
  const events = timeline(detail);
  const lastDecision = detail.history[0];

  return (
    <PortalFrame
      supabase={supabase}
      user={user}
      active={`/${role}s`}
      title={isWorker ? 'Review worker application' : 'Review resident application'}
      sub={submittedText(detail)}
      back={{ href: `/${role}s?tab=${detail.status}`, label: 'Queue' }}
      right={<Chip tone={chip.tone}>{chip.label}</Chip>}
    >
      {detail.accountStatus !== 'active' ? <div className="note red" role="status"><span><b>This account is suspended or closed.</b> It cannot be approved or sent back to verification until you reactivate it on the <Link href={`/users/${detail.id}`} className="b">account page</Link>.</span></div> : null}
      <div className="split">
        <div className="col" style={{ gap: 20 }}>
          <div className="card row" style={{ gap: 18 }}>
            <Avatar initials={initials(detail.name)} seed={detail.id} src={photoSrc} alt={detail.name ?? 'Applicant'} large />
            <div className="fx">
              <div className="xb" style={{ fontSize: 20 }}>{detail.name ?? 'No name'}</div>
              <div className="mut b" style={{ marginTop: 2 }}>
                {[detail.code ? `${noun} ID ${detail.code}` : null, detail.createdAt ? `Registered ${dateOnly(detail.createdAt)}` : null].filter(Boolean).join(' · ')}
              </div>
              <div className="mut b" style={{ marginTop: 2 }}>
                {isWorker
                  ? [w?.categories.join(', '), phasesText(w?.phases ?? [])].filter(Boolean).join(' · ')
                  : detail.addresses[0] ? `Phase ${detail.addresses[0].phase} · ${detail.addresses[0].lane} · House ${detail.addresses[0].plotNo}` : 'No address'}
              </div>
            </div>
          </div>

          {detail.duplicates.length > 0 ? (
            <div className="note y" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 6 }}>
              <span className="xb">Other accounts with the same {detail.duplicates.some((d) => d.match === 'cnic') ? 'CNIC' : 'phone number'}</span>
              {detail.duplicates.map((d) => (
                <span key={d.id}>
                  <Link href={`/${d.role === 'resident' ? 'residents' : 'workers'}/${d.id}`} className="b">{d.name ?? 'No name'}{d.code ? ` (${d.code})` : ''}</Link>
                  {' '}· {d.role} · {statusChip(d.status).label.toLowerCase()} · same {d.match === 'cnic' ? 'CNIC' : 'phone'}{d.accountStatus !== 'active' ? ` · account ${d.accountStatus}` : ''}
                </span>
              ))}
              <span className="mut" style={{ fontSize: 12.5 }}>One person may hold one worker and one resident account. Two worker accounts with the same CNIC are not possible; anything else here needs a closer look.</span>
            </div>
          ) : null}

          <div className="card col">
            <h2 className="h2">Personal information</h2>
            <Kv
              rows={[
                ['Full name', detail.name ?? '-'],
                [`${noun} ID`, detail.code ?? '-'],
                ['Phone', phoneText(detail.phone)],
                ['CNIC', detail.cnicMasked ?? '-'],
                ...(detail.dateOfBirth ? ([['Date of birth', dateOnly(detail.dateOfBirth)]] as [string, React.ReactNode][]) : []),
                ...(!isWorker ? ([['Email', detail.email ?? '-']] as [string, React.ReactNode][]) : []),
                ['Registered', detail.createdAt ? dateTime(detail.createdAt) : '-'],
                ['Account', detail.accountStatus === 'active' ? 'Active' : detail.accountStatus],
              ]}
            />
          </div>

          {isWorker && w ? (
            <div className="card col">
              <h2 className="h2">Professional information</h2>
              <Kv
                rows={[
                  ['Main service', w.categories[0] ?? 'None chosen'],
                  ['Other services', w.categories.length > 1 ? w.categories.slice(1).join(', ') : 'None'],
                  ['Experience', w.experienceYears != null ? `${w.experienceYears} years` : 'Not given'],
                  ['Service areas', phasesText(w.phases)],
                  ['Availability', w.availableToday === null ? '-' : w.availableToday ? 'Available today' : 'Not available today'],
                ]}
              />
              {w.about ? <div><div className="h3" style={{ marginBottom: 6 }}>Skills and description</div><div style={{ whiteSpace: 'pre-wrap' }}>{w.about}</div></div> : null}
              <div>
                <div className="h3" style={{ marginBottom: 6 }}>Voice introduction</div>
                {w.voicePath && urls[w.voicePath] ? <audio controls preload="none" src={urls[w.voicePath]} style={{ width: '100%' }} /> : <div className="mut" role={w.voicePath ? 'alert' : undefined}>{w.voicePath ? 'The voice introduction could not be loaded. Reload the page.' : 'No voice introduction was recorded.'}</div>}
              </div>
              {w.references.length > 0 ? (
                <div className="col g8">
                  <div className="h3">References</div>
                  {w.references.map((r) => (
                    <div key={`${r.name}${r.phone}`} className="row sb">
                      <span className="xb">{r.name}</span>
                      <span className="mut b">{phoneText(r.phone)}{r.address ? ` · ${r.address}` : ''}</span>
                    </div>
                  ))}
                </div>
              ) : null}
            </div>
          ) : null}

          <div className="card col">
            <h2 className="h2">Documents</h2>
            <div style={{ display: 'grid', gridTemplateColumns: isWorker ? 'repeat(4,minmax(0,1fr))' : 'minmax(0,1fr) minmax(0,1fr) minmax(0,1.4fr)', gap: 14, alignItems: 'start' }}>
              {types.map((t) => <DocTile key={t} type={t} doc={docOf(t)} urls={urls} height={isWorker ? 150 : 210} detail={detail} open={open} />)}
            </div>
            <div className="note g" style={{ fontWeight: 700 }}>
              <Icon>{ICONS.info}</Icon>
              Select a document to open it full size in a new tab. The link works for 5 minutes. Check the CNIC number on the card against the masked number above. Mark each document so the next reviewer sees what was checked.
            </div>
          </div>

          {!isWorker ? (
            <div className="card col">
              <h2 className="h2">Address match</h2>
              <div className="note g" style={{ flexDirection: 'column', gap: 4 }}>
                <span className="mut b" style={{ fontSize: 12, textTransform: 'uppercase', letterSpacing: '.05em' }}>Address the resident gave</span>
                {detail.addresses.length === 0 ? <span className="xb">No address</span> : detail.addresses.map((a) => (
                  <span key={`${a.phase}${a.lane}${a.plotNo}`} className="xb" style={{ fontSize: 15 }}>Phase {a.phase} · {a.lane} · House {a.plotNo}{a.floor ? ` · Floor ${a.floor}` : ''}</span>
                ))}
              </div>
              <span className="mut b" style={{ fontSize: 13 }}>Compare it with the address on the utility bill by eye. The bill must be from the last 3 months.</span>
            </div>
          ) : null}

          {detail.status === 'visit_hq' || detail.hqVisits.length > 0 ? (
            <div className="card col">
              <h2 className="h2">HQ visit</h2>
              {detail.status === 'visit_hq' && detail.reason ? <div className="note y">Why a visit is needed: {detail.reason}</div> : null}
              {detail.hqVisits.length === 0 ? <span className="mut">No visit scheduled or recorded yet.</span> : null}
              {detail.hqVisits.map((v) => (
                <div key={v.createdAt} className="col g4" style={{ borderBottom: '1px solid var(--line, #eee)', paddingBottom: 8 }}>
                  <div className="row sb">
                    <span className="xb">{v.scheduledFor ? `Visit on ${dateTime(v.scheduledFor)}` : 'Walk-in visit'}</span>
                    <Chip tone={v.status === 'completed' ? 'ok' : v.status === 'scheduled' ? 'blue' : v.status === 'missed' ? 'red' : 'gray'}>{visitStatusText(v.status)}</Chip>
                  </div>
                  {v.note ? <span className="mut">{v.note}</span> : null}
                  {v.outcomeNote ? <span>{v.outcomeNote}</span> : null}
                  <span className="mut" style={{ fontSize: 12 }}>
                    {v.scheduledFor && v.createdBy ? `Scheduled by ${v.createdBy}` : ''}{v.recordedAt ? `${v.scheduledFor && v.createdBy ? ' · ' : ''}Recorded by ${v.recordedBy ?? 'staff'}, ${dateTime(v.recordedAt)}` : ''}
                  </span>
                </div>
              ))}
              {detail.status === 'visit_hq' ? (
                <div className="col" style={{ gap: 14 }}>
                  <details>
                    <summary className="btn out sm" style={{ cursor: 'pointer' }}>{openVisit ? 'Move the visit' : 'Schedule a visit'}</summary>
                    <div style={{ marginTop: 10 }}>
                      <VisitScheduleForm profileId={detail.id} role={role} hasOpen={!!openVisit} />
                    </div>
                  </details>
                  <KeepOpen initial={!!openVisit}>
                    <summary className="btn out sm" style={{ cursor: 'pointer' }}>{openVisit ? 'Record the visit' : 'Record a walk-in visit'}</summary>
                    <div style={{ marginTop: 10 }}>
                      <ActionForm
                        action={recordVisitAction}
                        hidden={{ profileId: detail.id, role }}
                        submit="Save visit"
                        tone="soft"
                        fields={[
                          { name: 'outcome', kind: 'select', label: 'What happened', required: true, options: (openVisit ? VISIT_OUTCOMES : VISIT_OUTCOMES.filter((o) => o.value === 'completed')).map((o) => ({ value: o.value, label: o.label })) },
                          { name: 'note', kind: 'textarea', label: 'Verification notes', required: true, maxLength: 1000, placeholder: 'What was checked at HQ, what was seen.' },
                        ]}
                      />
                    </div>
                  </KeepOpen>
                  <span className="mut" style={{ fontSize: 12.5 }}>After the visit is recorded, approve or reject on the right.</span>
                </div>
              ) : null}
            </div>
          ) : null}

          <div className="card col">
            <h2 className="h2">Internal notes</h2>
            <span className="mut" style={{ fontSize: 12.5 }}>Only DHA staff see these notes. The applicant never does.</span>
            {detail.notes.map((n) => (
              <div key={n.at} className="col g4">
                <span style={{ whiteSpace: 'pre-wrap' }}>{n.body}</span>
                <span className="mut" style={{ fontSize: 12 }}>{n.by ?? 'Staff'} · {dateTime(n.at)}</span>
              </div>
            ))}
            <ActionForm action={addNoteAction} hidden={{ profileId: detail.id, role }} submit="Add note" tone="soft" fields={[{ name: 'body', kind: 'textarea', label: 'New note', required: true, maxLength: 1000, rows: 2 }]} />
          </div>

          <div className="card col">
            <h2 className="h2">Verification history</h2>
            {events.length === 0 ? <span className="mut">Nothing recorded yet.</span> : null}
            {events.map((e, i) => (
              <div key={`${e.at}${i}`} className="col g4">
                <div className="row sb">
                  <span className="xb">{e.title}</span>
                  <span className="mut b" style={{ fontSize: 12.5 }}>{dateTime(e.at)}{e.by ? ` · ${e.by}` : ''}</span>
                </div>
                {e.detail ? <span className="mut">{e.detail}</span> : null}
              </div>
            ))}
          </div>
        </div>

        <div className="col" style={{ gap: 16, position: 'sticky', top: 16 }}>
          {open && blockers.length > 0 ? (
            <div className="note red" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 4 }}>
              <span className="xb">Cannot be approved yet</span>
              {blockers.map((b) => <span key={b}>{b}</span>)}
              <span style={{ fontSize: 12.5 }}>{visitBlocks && blockers.length === 1 ? 'Record under HQ visit what happened, then approve.' : 'Use Request resubmission, Send to HQ or Reject instead.'}</span>
            </div>
          ) : null}
          {open ? (
            <DecisionForm key={detail.version} role={role} profileId={detail.id} version={detail.version} />
          ) : (
            <div className="card col">
              <h2 className="h2">Decision</h2>
              <div className="note g">
                This application is {chip.label.toLowerCase()}.
                {lastDecision ? ` ${dateTime(lastDecision.decidedAt)}${lastDecision.by ? ` by ${lastDecision.by}` : ''}.` : ''}
                {detail.reason ? ` Reason given: ${detail.reason}` : ''}
              </div>
              <span className="mut b" style={{ fontSize: 13 }}>
                {detail.status === 'approved'
                  ? 'Suspension, jobs, dues, reports and reviews are handled on the Users, Jobs, Dues and Reports pages, not here.'
                  : 'Only applications that are pending or asked to visit HQ can get a new decision.'}
              </span>
            </div>
          )}
          {detail.status === 'rejected' ? <ReopenForm role={role} profileId={detail.id} /> : null}
          {isWorker && detail.status === 'approved' && detail.accountStatus === 'active' ? (
            <div className="card col" style={{ gap: 10 }}>
              <h2 className="h2">Send back to verification</h2>
              <span className="mut b" style={{ fontSize: 13 }}>
                Only when a genuine issue is found after approval. The worker goes to Visit HQ, stops seeing new jobs and is told your reason. Not possible while the worker has a scheduled or in-progress job or a quote waiting for a customer: sort those out on the Jobs page first.
              </span>
              <details>
                <summary className="btn out sm" style={{ cursor: 'pointer' }}>Send to HQ for verification</summary>
                <div style={{ marginTop: 10 }}>
                  <ActionForm action={reopenApprovedAction} hidden={{ profileId: detail.id }} submit="Send worker to HQ" tone="red" full fields={[{ name: 'reason', kind: 'textarea', label: 'Reason (the worker will see this)', required: true, maxLength: 500, placeholder: 'For example: please bring your original CNIC to the DHA office.' }]} />
                </div>
              </details>
            </div>
          ) : null}
        </div>
      </div>
    </PortalFrame>
  );
}
