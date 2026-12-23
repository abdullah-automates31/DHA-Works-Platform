import assert from 'node:assert/strict';
import { test } from 'node:test';
import { blockerText, bucketForDoc, docLabel, parseClosureFacts, parseCounts, parseRequests } from './parse.ts';

const ID = '11111111-1111-4111-8111-111111111111';
const W = '22222222-2222-4222-8222-222222222222';

test('rows are parsed; unknown kinds, statuses and bad ids are dropped', () => {
  const { total, rows } = parseRequests({
    total: 4,
    rows: [
      { id: ID, worker_id: W, worker_name: 'Ali', worker_phone: '+923001234567', kind: 'support', status: 'open', subject: 'S', body: 'B', created_at: '2026-11-19T10:00:00Z' },
      { id: ID, worker_id: W, kind: 'hack', status: 'open', created_at: 'x' },
      { id: ID, worker_id: W, kind: 'support', status: 'weird', created_at: 'x' },
      { id: 'nope', worker_id: W, kind: 'support', status: 'open', created_at: 'x' },
    ],
  });
  assert.equal(total, 4);
  assert.equal(rows.length, 1);
  assert.equal(rows[0]?.workerName, 'Ali');
  assert.equal(rows[0]?.reply, null);
});

test('nothing or junk gives empty results, not a crash', () => {
  assert.deepEqual(parseRequests(null), { total: 0, rows: [] });
  assert.deepEqual(parseCounts('x'), { open: 0, support: 0, document: 0, changes: 0, deactivation: 0 });
  assert.deepEqual(parseCounts({ open: 5, support: 2, document: 1, changes: 2, deactivation: 3 }), { open: 5, support: 2, document: 1, changes: 2, deactivation: 3 });
});

test('document labels and buckets', () => {
  assert.equal(docLabel('police_cert'), 'Police certificate');
  assert.equal(docLabel(null), 'Document');
  assert.equal(bucketForDoc('profile_photo'), 'worker-media');
  assert.equal(bucketForDoc('cnic_front'), 'identity');
  assert.equal(bucketForDoc('police_cert'), 'identity');
});

test('closure requests: the new kind and status are accepted, bad ones still dropped', () => {
  const { rows } = parseRequests({
    total: 3,
    rows: [
      { id: ID, worker_id: W, kind: 'deactivation', status: 'open', subject: 'Close my account', body: 'Moving', created_at: '2026-12-01T10:00:00Z' },
      { id: ID, worker_id: W, kind: 'deactivation', status: 'withdrawn', created_at: '2026-12-01T10:00:00Z' },
      { id: ID, worker_id: W, kind: 'deactivation', status: 'cancelled', created_at: '2026-12-01T10:00:00Z' },
    ],
  });
  assert.deepEqual(rows.map((r) => [r.kind, r.status]), [['deactivation', 'open'], ['deactivation', 'withdrawn']]);
});

test('the closure checks: what blocks, what is only for review', () => {
  const clean = parseClosureFacts({ owed: 0, pending_payments: 0, pending_total: 0, active_jobs: 0, active_job_list: [], open_reports: 0, open_report_list: [], blockers: [], can_approve: true });
  assert.equal(clean?.canApprove, true);
  assert.deepEqual(clean?.blockers, []);
  const busy = parseClosureFacts({
    owed: 200, pending_payments: 1, pending_total: 50, active_jobs: 2, active_job_list: [{ code: 'DW-2001', title: 'Tap', status: 'scheduled' }, 'junk'],
    open_reports: 1, open_report_list: [{ code: 'RP-0401', kind: 'no_show', status: 'open' }], blockers: ['active_jobs', 'dues_owed', 'payments_pending', 7], can_approve: false,
  });
  assert.equal(busy?.canApprove, false);
  assert.equal(busy?.owed, 200);
  assert.equal(busy?.activeJobList.length, 1);
  assert.equal(busy?.openReportList[0]?.code, 'RP-0401');
  assert.deepEqual(busy?.blockers, ['active_jobs', 'dues_owed', 'payments_pending']);
  // open reports are listed for staff but never block (they are not in the blockers)
  assert.equal(parseClosureFacts({ open_reports: 3, blockers: [], can_approve: true })?.canApprove, true);
  assert.equal(parseClosureFacts(null), null);
  assert.equal(parseClosureFacts({ owed: 1 }), null, 'an answer without can_approve is not trusted');
  assert.equal(blockerText(['active_jobs', 'dues_owed', 'payments_pending']).length, 3);
  assert.equal(blockerText(['something_new'])[0], 'something_new');
});

test('a changed sign-in number or name says Changed, not Waiting (it is already in force); other requests keep their chips', async () => {
  const { statusChip } = await import('./parse.ts');
  assert.deepEqual(statusChip('phone_change', 'open'), { tone: 'ok', label: 'Changed' });
  assert.deepEqual(statusChip('phone_change', 'done'), { tone: 'gray', label: 'Reviewed' });
  assert.deepEqual(statusChip('name_change', 'open'), { tone: 'ok', label: 'Changed' });
  assert.equal(statusChip('name_change', 'done').label, 'Reviewed');
  assert.equal(statusChip('support', 'open').label, 'Waiting');
  assert.equal(statusChip('document', 'rejected').label, 'Rejected');
  assert.equal(statusChip('deactivation', 'approved').label, 'Account closed');
});

test('only an open document request asks staff to reload before they decide', async () => {
  const { fileMissingText } = await import('./parse.ts');
  assert.match(fileMissingText(true, true), /before you decide/);
  assert.doesNotMatch(fileMissingText(true, false), /decide|reload/i);
  assert.equal(fileMissingText(false, true), fileMissingText(false, false));
});
