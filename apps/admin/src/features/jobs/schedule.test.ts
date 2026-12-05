import assert from 'node:assert/strict';
import test from 'node:test';
import { overdueByText, parseJobSchedule, requestedVisitText, timeAnswerText, timeAskText } from './parse.ts';

const Q = '00000000-0000-0000-0000-0000000000a1';

const base = (over: Record<string, unknown> = {}) => ({
  requested: { preferred_date: '2026-12-06', window_from: null, window_to: null, urgency: 'scheduled' },
  agreed: { start: '2026-12-06T12:00:00+00:00', end: '2026-12-06T13:00:00+00:00' },
  overdue: null,
  quotes: [{
    id: Q, worker_name: 'Usman One', status: 'accepted', accepted: true, proposed_start: '2026-12-06T10:00:00+00:00', proposed_end: null,
    visit_start: '2026-12-06T12:00:00+00:00', visit_end: '2026-12-06T13:00:00+00:00', revision: 1,
    requests: [{ round: 1, from: '2026-12-06T12:00:00+00:00', to: null, status: 'accepted', response_time: '2026-12-06T12:00:00+00:00', asked_at: '2026-12-05T08:00:00+00:00', answered_at: '2026-12-05T09:00:00+00:00' }],
  }],
  ...over,
});

test('the schedule is read with its requests', () => {
  const s = parseJobSchedule(base());
  assert.ok(s);
  assert.equal(s.preferredDate, '2026-12-06');
  assert.equal(s.agreedStart, '2026-12-06T12:00:00+00:00');
  assert.equal(s.overdue, null);
  assert.equal(s.quotes.length, 1);
  assert.equal(s.quotes[0]?.requests[0]?.status, 'accepted');
  assert.equal(s.quotes[0]?.proposedStart, '2026-12-06T10:00:00+00:00');
});

test('a bad reply is refused, a bad row is dropped', () => {
  assert.equal(parseJobSchedule(null), null);
  assert.equal(parseJobSchedule('nope'), null);
  const s = parseJobSchedule(base({
    quotes: [
      { id: 'not-a-uuid', status: 'sent', requests: [] },
      { id: Q, status: 'sent', worker_name: 'A', accepted: false, requests: [{ round: 1, status: 'maybe' }, { round: 2, from: '2026-12-06T12:00:00Z', status: 'declined' }] },
    ],
  }));
  assert.equal(s?.quotes.length, 1);
  assert.equal(s?.quotes[0]?.requests.length, 1);
  assert.equal(s?.quotes[0]?.requests[0]?.round, 2);
});

test('a job with nothing agreed and no quote still reads', () => {
  const s = parseJobSchedule({ requested: { preferred_date: null }, agreed: { start: null, end: null }, overdue: null, quotes: [] });
  assert.ok(s);
  assert.equal(s.agreedStart, null);
  assert.deepEqual(s.quotes, []);
});

test('the overdue state carries the minutes', () => {
  const s = parseJobSchedule(base({ overdue: { since: '2026-12-06T14:00:00+00:00', minutes: 185 } }));
  assert.deepEqual(s?.overdue, { since: '2026-12-06T14:00:00+00:00', minutes: 185 });
});

test('overdue wording is counted in whole hours, then whole days, like the worker app', () => {
  assert.equal(overdueByText(120), 'Overdue by 2 hours');
  assert.equal(overdueByText(185), 'Overdue by 3 hours');
  assert.equal(overdueByText(60 * 23 + 59), 'Overdue by 23 hours');
  assert.equal(overdueByText(60 * 24), 'Overdue by 1 day');
  assert.equal(overdueByText(60 * 24 * 3 + 5), 'Overdue by 3 days');
  assert.equal(overdueByText(-5), 'Overdue by 0 hours');
});

test('what the customer asked for: a day, a day with a time, or nothing', () => {
  assert.match(requestedVisitText({ preferredDate: '2026-12-06', windowFrom: null, windowTo: null }), /6 Dec 2026 \(day only, the worker proposes the time\)/);
  assert.match(requestedVisitText({ preferredDate: '2026-12-06', windowFrom: '14:00:00', windowTo: null }), /6 Dec 2026, 14:00$/);
  assert.match(requestedVisitText({ preferredDate: '2026-12-06', windowFrom: '14:00:00', windowTo: '15:00:00' }), /6 Dec 2026, 14:00 to 15:00$/);
  assert.equal(requestedVisitText({ preferredDate: null, windowFrom: null, windowTo: null }), 'No day chosen');
});

test('a request is worded as an exact time or a window, and every answer has words', () => {
  assert.match(timeAskText({ from: '2026-12-06T12:00:00Z', to: null }), /5:00 PM/);
  assert.match(timeAskText({ from: '2026-12-06T12:00:00Z', to: '2026-12-06T14:00:00Z' }), /5:00 PM to 7:00 PM/);
  assert.equal(timeAskText({ from: null, to: null }), '-');
  assert.equal(timeAnswerText({ status: 'pending', responseTime: null, answeredAt: null }), 'Waiting for the worker to answer');
  assert.match(timeAnswerText({ status: 'accepted', responseTime: '2026-12-06T12:00:00Z', answeredAt: null }), /^The worker accepted .*5:00 PM/);
  assert.match(timeAnswerText({ status: 'countered', responseTime: '2026-12-06T13:00:00Z', answeredAt: null }), /^The worker suggested .*6:00 PM/);
  assert.match(timeAnswerText({ status: 'declined', responseTime: null, answeredAt: null }), /^The worker declined, so the quote was withdrawn/);
});
