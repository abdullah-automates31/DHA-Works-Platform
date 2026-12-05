import assert from 'node:assert/strict';
import test from 'node:test';
import { dueSummaryText, parseJobMoney, parseLiveJobs, quoteStatusText, type MoneyDue } from './parse.ts';

const A = '00000000-0000-0000-0000-0000000000a1';
const B = '00000000-0000-0000-0000-0000000000b2';

const quote = (over: Record<string, unknown> = {}) => ({
  id: A, worker_id: B, worker_name: 'Bilal Two', status: 'accepted', accepted: true, held: false,
  labour: 1000, materials: 300, other_amount: 0, total: 1300, dha_fee: 200, revisions: 0, sent_at: '2026-12-05T08:00:00Z', decided_at: null, reject_reason: null, ...over,
});

test('every quote is read, with its fee', () => {
  const m = parseJobMoney({ quotes: [quote(), quote({ id: B, status: 'rejected', accepted: false, dha_fee: 120, reject_reason: 'too dear' })], due: null });
  assert.ok(m);
  assert.equal(m.quotes.length, 2);
  assert.equal(m.quotes[0]?.dhaFee, 200);
  assert.equal(m.quotes[1]?.rejectReason, 'too dear');
  assert.equal(m.due, null);
});

test('a quote without a valid id is dropped, never half drawn', () => {
  const m = parseJobMoney({ quotes: [quote({ id: 'nope' }), quote()], due: null });
  assert.equal(m?.quotes.length, 1);
});

test('a reply that is not an object is null (the page shows a notice)', () => {
  assert.equal(parseJobMoney(null), null);
  assert.equal(parseJobMoney('x'), null);
  assert.equal(parseJobMoney([]), null);
});

test('the due keeps its status and amounts; an unknown status means no due', () => {
  const good = parseJobMoney({ quotes: [], due: { amount: 200, paid: 50, remaining: 150, accrued_at: '2026-12-05T08:00:00Z', due_at: '2026-12-10T08:00:00Z', waived: false, status: 'overdue' } });
  assert.equal(good?.due?.status, 'overdue');
  assert.equal(good?.due?.remaining, 150);
  const bad = parseJobMoney({ quotes: [], due: { amount: 200, status: 'weird' } });
  assert.equal(bad?.due, null);
});

test('quote states are worded for staff', () => {
  assert.equal(quoteStatusText({ status: 'rejected', held: false }), 'Rejected by the customer');
  assert.equal(quoteStatusText({ status: 'not_selected', held: false }), 'Another worker was chosen');
  assert.match(quoteStatusText({ status: 'sent', held: true }), /Held/);
  assert.equal(quoteStatusText({ status: 'sent', held: false }), 'Waiting for the customer');
  assert.equal(quoteStatusText({ status: 'some_new_state', held: false }), 'some new state');
});

const due = (status: MoneyDue['status'], remaining: number): MoneyDue => ({ amount: 200, paid: 200 - remaining, remaining, accruedAt: null, dueAt: null, waived: status === 'waived', waivedAt: null, waiveReason: null, status });

test('the due card says what is going on', () => {
  assert.equal(dueSummaryText(0, null, true), 'No DHA fee on this job.');
  assert.match(dueSummaryText(200, null, false), /becomes a due when the worker records the cash/);
  assert.equal(dueSummaryText(200, due('paid', 0), true), 'Paid in full.');
  assert.equal(dueSummaryText(200, due('waived', 0), true), 'This due was waived by staff.');
  assert.match(dueSummaryText(200, due('overdue', 150), true), /Rs 150 still to pay \(overdue\)/);
  assert.match(dueSummaryText(200, due('due', 200), true), /Rs 200 still to pay\./);
});

test('live jobs for the suspend box', () => {
  const rows = parseLiveJobs([
    { id: A, code: 'DW-1', title: 'Tap', status: 'scheduled', scheduled_start: '2026-12-06T09:00:00Z', started_at: null, resident_name: 'Rida', already_flagged: false, overdue: true },
    { id: 'bad', status: 'scheduled' },
    { id: B, code: 'DW-2', title: 'Fan', status: 'in_progress', resident_name: null, already_flagged: true },
  ]);
  assert.equal(rows.length, 2);
  assert.equal(rows[0]?.overdue, true);
  assert.equal(rows[1]?.residentName, 'Unknown');
  assert.equal(rows[1]?.alreadyFlagged, true);
  assert.deepEqual(parseLiveJobs(null), []);
});
