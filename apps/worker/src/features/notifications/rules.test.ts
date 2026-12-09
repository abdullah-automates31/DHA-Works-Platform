import assert from 'node:assert/strict';
import { test } from 'node:test';

import { describe, groupNotices, opensDetail, unreadIds, type Notice } from './rules.ts';

const now = new Date(2026, 9, 30, 15, 0);
const at = (h: number, day = 30) => new Date(2026, 9, day, h, 0).toISOString();
const n = (patch: Partial<Notice>): Notice => ({ id: 'n1', type: 'quote_accepted', jobId: 'j1', payload: { title: 'Bathroom flush tank leak' }, readAt: null, createdAt: at(14), ...patch });

test('quote accepted names the job and the visit, never the resident', () => {
  const v = describe(n({ payload: { title: 'Bathroom flush tank leak', start: new Date(2026, 9, 31, 11, 0).toISOString() } }), now);
  assert.equal(v.title, 'Quote accepted');
  assert.equal(v.body, 'Your quote for Bathroom flush tank leak was accepted. Visit tomorrow, 11 AM.');
  assert.equal(v.opensJob, true);
});

test('each worker-facing type has its own words', () => {
  const title = (type: string) => describe(n({ type }), now).title;
  assert.equal(title('quote_not_selected'), 'Quote rejected');
  assert.equal(title('busy_eta_needed'), 'Tell the customer how long you need');
  assert.equal(title('busy_eta_expired'), 'Your quote was withdrawn');
  assert.equal(title('quote_rejected'), 'You are off this job');
  assert.equal(title('job_cancelled'), 'Job cancelled');
  // The assigned worker can open a cancelled job again (0099) and read why it closed; a notice with no job opens nothing.
  const cancelled = describe(n({ type: 'job_cancelled' }), now);
  assert.equal(cancelled.body, "This job has been cancelled. Do not travel to the customer's address.");
  assert.equal(cancelled.opensJob, true);
  assert.equal(describe(n({ type: 'job_cancelled', jobId: null }), now).opensJob, false);
  assert.equal(describe(n({ type: 'quote_rejected' }), now).opensJob, false);
  assert.equal(describe(n({ type: 'quote_not_selected' }), now).opensJob, false);
  assert.equal(describe(n({ type: 'busy_eta_needed' }), now).opensJob, true);
  assert.equal(describe(n({ type: 'busy_eta_expired' }), now).opensJob, false);
  assert.equal(title('job_expired'), 'Job expired');
  assert.equal(title('cash_collected'), 'Job closed');
  // A price difference never disputes a job (Shariq, 27 Oct): an old cash_disputed row must not claim a dispute.
  const legacy = describe(n({ type: 'cash_disputed' }), now);
  assert.equal(legacy.title, 'Cash update');
  assert.doesNotMatch(`${legacy.title} ${legacy.body}`, /differ|match|dispute|DHA staff/i);
  assert.equal(title('job_stuck'), 'Job needs an update');
  assert.equal(title('cancellation_requested'), 'Cancellation requested');
  assert.equal(describe(n({ type: 'verification_decided', jobId: null, payload: { decision: 'approve' } }), now).title, 'You are approved');
  assert.equal(describe(n({ type: 'verification_decided', jobId: null, payload: { decision: 'reject' } }), now).title, 'Application not approved');
  assert.equal(describe(n({ type: 'verification_decided', jobId: null, payload: { decision: 'visit_hq' } }), now).title, 'Please visit the DHA office');
  assert.equal(describe(n({ type: 'account_reactivated', jobId: null, payload: {} }), now).title, 'Account active again');
  const signIn = describe(n({ type: 'new_sign_in', jobId: null, payload: {} }), now);
  assert.equal(signIn.title, 'New sign-in');
  assert.equal(signIn.opensJob, false);
  assert.match(signIn.body, /call DHA support/i);
  const warn = describe(n({ type: 'report_warning', jobId: null, payload: { message: 'Please be on time.' } }), now);
  assert.equal(warn.title, 'Warning from DHA staff');
  assert.equal(warn.body, 'Please be on time.');
  assert.equal(describe(n({ type: 'staff_message', jobId: null, payload: { text: 'Upload a new certificate.' } }), now).body, 'Upload a new certificate.');
  assert.match(describe(n({ type: 'cancellation_declined', payload: { title: 'Tap job', message: 'Please attend.' } }), now).body, /did not approve the cancellation of Tap job. Please attend./);
  assert.match(describe(n({ type: 'quote_not_selected' }), now).body, /The customer rejected your quote for Bathroom flush tank leak\. Find more jobs\./);
});

test('a missing title is replaced by a neutral phrase, an unknown type still shows something', () => {
  assert.equal(describe(n({ payload: null }), now).body, 'Your quote for your job was accepted.');
  const unknown = describe(n({ type: 'something_new', jobId: null, payload: null }), now);
  assert.equal(unknown.title, 'New update');
  assert.equal(unknown.opensJob, false);
});

test('notices are grouped Today and Earlier, newest first', () => {
  const groups = groupNotices([n({ id: 'a', createdAt: at(9) }), n({ id: 'b', createdAt: at(14) }), n({ id: 'c', createdAt: at(10, 28) })], now);
  assert.deepEqual(groups.map((g) => [g.key, g.items.map((i) => i.id)]), [['today', ['b', 'a']], ['earlier', ['c']]]);
  assert.deepEqual(groupNotices([], now), []);
  assert.deepEqual(groupNotices([n({ createdAt: at(10, 28) })], now).map((g) => g.key), ['earlier']);
});

test('unread ids drive Mark all read', () => {
  assert.deepEqual(unreadIds([n({ id: 'a' }), n({ id: 'b', readAt: at(10) })]), ['a']);
});

test('a worker taken off a job is told neutrally, with no reason and no customer detail', () => {
  const v = describe(n({ type: 'quote_rejected' }), now);
  assert.equal(v.body, "You are no longer on this job. Do not travel to the customer's address.");
  assert.doesNotMatch(v.body, /Bathroom|customer rejected|reason/i);
});

test('a new job notification opens the job detail where the worker can accept it', () => {
  const v = describe(n({ type: 'new_job', payload: { title: 'Tap leak', phase: 6 } }), now);
  assert.equal(v.title, 'New job');
  assert.match(v.body, /Phase 6: Tap leak/);
  assert.equal(v.opensJob, true);
  assert.equal(opensDetail(n({ type: 'new_job' })), true);
  assert.equal(opensDetail(n({ type: 'quote_accepted' })), false);
});

test('report tracking and suspension notices say what happened without naming anyone or the punishment', () => {
  const made = (type: string, payload: Record<string, unknown> | null) => describe(n({ type, jobId: null, payload }), now);
  const received = made('report_received', { code: 'RP-0412' });
  assert.equal(received.title, 'We received your report');
  assert.equal(received.opensReports, true);
  assert.equal(received.opensJob, false);
  assert.equal(made('report_in_review', { code: 'RP-0412' }).title, 'Your report is being reviewed');
  assert.equal(made('report_resolved', { code: 'RP-0412', outcome: 'action_taken' }).body, 'DHA reviewed your report and took action.');
  assert.equal(made('report_resolved', { code: 'RP-0412', outcome: 'no_action' }).body, 'DHA reviewed your report. No action was needed.');
  assert.equal(made('report_resolved', { code: 'RP-0412' }).body, 'DHA reviewed your report. No action was needed.');
  assert.equal(made('report_resolved', null).opensReports, true);
  const all = JSON.stringify([received, made('report_resolved', { outcome: 'action_taken' })]).toLowerCase();
  for (const word of ['suspend', 'warning']) assert.equal(all.includes(word), false, word);
});

test('a suspension notice carries the reason and, when there is one, the end date', () => {
  const made = (payload: Record<string, unknown> | null) => describe(n({ type: 'account_suspended', jobId: null, payload }), now);
  const until = new Date(2026, 10, 21, 10, 0).toISOString();
  assert.equal(made({ message: 'Rude behaviour', until }).title, 'Your account is suspended');
  assert.equal(made({ message: 'Rude behaviour', until }).body, 'Reason: Rude behaviour. It ends on 21 Nov 2026.');
  assert.equal(made({ message: 'Rude behaviour', until: null }).body, 'Reason: Rude behaviour. DHA staff will tell you when it ends.');
  assert.equal(made(null).body, 'DHA staff suspended your account. Contact DHA support.');
  assert.equal(made({ message: 'x', until }).icon, 'alert');
  assert.equal(made({ message: 'x', until }).opensJob, false);
});

test('"active again" says whether the suspension ended by itself', () => {
  const made = (payload: Record<string, unknown> | null) => describe(n({ type: 'account_reactivated', jobId: null, payload }), now);
  assert.equal(made({ expired: true }).body, 'Your suspension has ended. You can use the app again.');
  assert.equal(made({ expired: false }).body, 'DHA staff reactivated your account. You can use the app again.');
  assert.equal(made(null).body, 'DHA staff reactivated your account. You can use the app again.');
});

test('a verification decision tells the applicant what staff wrote, and old notices keep the general sentence', () => {
  const made = (payload: Record<string, unknown> | null) => describe(n({ type: 'verification_decided', jobId: null, payload }), now);
  assert.equal(made({ decision: 'ask_for_changes', reason: 'Utility bill must be less than 3 months old.' }).body, 'What to fix: Utility bill must be less than 3 months old.');
  assert.equal(made({ decision: 'ask_for_changes', reason: 'Utility bill must be less than 3 months old.' }).title, 'Changes needed');
  assert.equal(made({ decision: 'visit_hq', reason: 'Bring your original CNIC.' }).body, 'Visit the DHA office. Bring your original CNIC.');
  assert.equal(made({ decision: 'reject', reason: 'CNIC does not match.' }).body, 'Reason: CNIC does not match.');
  assert.equal(made({ decision: 'approve' }).title, 'You are approved');
  // a notice written before 0053 has no reason
  assert.match(made({ decision: 'ask_for_changes' }).body, /fix something in your application/);
  assert.match(made({ decision: 'reject' }).body, /could not approve/);
  assert.equal(made({ decision: 'ask_for_changes', reason: '   ' }).body, made({ decision: 'ask_for_changes' }).body);
});

test('the one-hour reminder names the job and opens it', () => {
  const v = describe(n({ type: 'job_reminder', payload: { title: 'Bathroom flush tank leak', start: new Date(2026, 9, 30, 16, 0).toISOString() } }), now);
  assert.equal(v.title, 'Visit in one hour');
  assert.match(v.body, /Bathroom flush tank leak/);
  assert.match(v.body, /4 PM/);
  assert.equal(v.opensJob, true);
});

test('dues notices open My Dues and carry the amounts, never a job', () => {
  const dues = (type: string, payload: Record<string, unknown>) => describe(n({ type, jobId: null, payload }), now);
  const soon = dues('dues_reminder', { owed: 350, overdue: 0 });
  assert.equal(soon.title, 'DHA dues reminder');
  assert.equal(soon.body, 'You owe DHA Rs 350. Pay it in My Dues before it is due.');
  assert.equal(soon.opensDues, true);
  assert.equal(soon.opensJob, false);
  assert.match(dues('dues_reminder', { owed: 350, overdue: 50 }).body, /Rs 50 overdue/);
  assert.equal(dues('dues_payment_decided', { status: 'confirmed', amount: 250 }).title, 'Payment confirmed');
  assert.equal(dues('dues_payment_decided', { status: 'confirmed', amount: 250 }).body, 'DHA confirmed your payment of Rs 250.');
  const rejected = dues('dues_payment_decided', { status: 'rejected', amount: 250, reason: 'Transaction not found' });
  assert.equal(rejected.title, 'Payment not accepted');
  assert.match(rejected.body, /Transaction not found/);
  assert.equal(rejected.opensDues, true);
  const warning = dues('dues_warning', { message: 'Please pay this week.' });
  assert.equal(warning.title, 'Warning from DHA');
  assert.equal(warning.body, 'Please pay this week.');
  assert.equal(warning.opensDues, true);
});

test('a job closed because nobody visited it is explained and does not open a job screen', () => {
  const view = describe(n({ type: 'job_closed_no_visit' }), now);
  assert.equal(view.title, 'Job closed: no visit recorded');
  assert.match(view.body, /Bathroom flush tank leak was closed because no visit was recorded\. If you did the work, contact DHA support\./);
  assert.equal(view.opensJob, false);
});

// ---- audit items 6 to 8 and 4 to 5: the new notices ---------------------------------------------------------------------------------
test('the 20-hour warning names the job and opens it (worker side, 0098)', () => {
  const v = describe(n({ type: 'job_expiring', payload: { title: 'Kitchen sink leakage', code: 'DW-2807' } }), now);
  assert.equal(v.title, 'Job expires soon');
  assert.equal(v.body, 'DW-2807 (Kitchen sink leakage) expires soon. Send or check your quote before it closes.');
  assert.equal(v.opensJob, true);
  assert.equal(describe(n({ type: 'job_expiring', payload: { title: 'Kitchen sink leakage' } }), now).body, 'Kitchen sink leakage expires soon. Send or check your quote before it closes.', 'without a code it still reads well');
});

test('an expired job names its code when the notice has one', () => {
  assert.equal(describe(n({ type: 'job_expired', payload: { title: 'Kitchen sink leakage', code: 'DW-2807' } }), now).body, 'DW-2807 (Kitchen sink leakage) expired before a worker was chosen.');
  assert.equal(describe(n({ type: 'job_expired', payload: { title: 'Kitchen sink leakage' } }), now).body, 'Kitchen sink leakage expired before a worker was chosen.');
  assert.equal(describe(n({ type: 'job_expired' }), now).opensJob, true);
});

test('an overdue visit notice names the job and the agreed time and opens the job (0098)', () => {
  const v = describe(n({ type: 'job_overdue', payload: { title: 'Kitchen sink leakage', code: 'DW-2807', start: new Date(2026, 9, 30, 10, 0).toISOString() } }), now);
  assert.equal(v.title, 'Visit overdue');
  assert.equal(v.body, 'DW-2807 (Kitchen sink leakage) was booked for today, 10 AM and has not been started. Open it to start the job, or tell DHA if you could not come.');
  assert.equal(v.opensJob, true);
  assert.equal(v.icon, 'alert');
  assert.match(describe(n({ type: 'job_overdue', payload: { title: 'Kitchen sink leakage' } }), now).body, /booked for an earlier time/, 'a notice with no time still reads well');
});

test('complaint notices open My reports and never say who complained or what was said (0099)', () => {
  for (const type of ['report_about_review', 'report_about_closed']) {
    const v = describe(n({ type, jobId: null, payload: { code: 'RP-0007', message: 'SECRET customer text' } }), now);
    assert.equal(v.opensReports, true);
    assert.equal(v.opensJob, false);
    assert.doesNotMatch(`${v.title} ${v.body}`, /SECRET|RP-0007/);
  }
  assert.equal(describe(n({ type: 'report_about_review', jobId: null }), now).title, 'A complaint is being reviewed');
  assert.equal(describe(n({ type: 'report_about_closed', jobId: null }), now).title, 'Complaint closed');
});

test('hq_visit_scheduled: the booked or moved DHA office visit, with the time only', () => {
  const booked = describe(n({ type: 'hq_visit_scheduled', jobId: null, payload: { start: '2026-11-08T05:30:00Z', moved: false } }), now);
  assert.equal(booked.title, 'Your DHA office visit is booked');
  assert.match(booked.body, /^Please come to the DHA office .+\.$/);
  assert.doesNotMatch(booked.body, /\{/);
  assert.equal(booked.opensJob, false);
  assert.equal(describe(n({ type: 'hq_visit_scheduled', jobId: null, payload: { start: '2026-11-08T05:30:00Z', moved: true } }), now).title, 'Your DHA office visit was moved');
  assert.match(describe(n({ type: 'hq_visit_scheduled', jobId: null, payload: {} }), now).body, /booked your office visit/);
});
