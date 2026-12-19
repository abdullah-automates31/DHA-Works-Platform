import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parseDashboard } from './parse.ts';
import { attentionText, countText, feeDot, showsPriority, stuckReasonText, activityHref, agoText, attentionHref, barPercent, dateLine, feeRows, KIND_CHIP, maxStage, oldestText, parseCustomRange, parseRange, RANGES, rangeTitle, dayNumber, dayText, rs, STAGE_ROWS, stageHref, upcomingHref } from './rules.ts';

const ID = '00000000-0000-4000-8000-0000000000b1';
const now = new Date('2026-11-07T12:00:00Z');
const ago = (min: number) => new Date(now.getTime() - min * 60_000).toISOString();

test('a full reply is parsed', () => {
  const d = parseDashboard({
    workers_pending: { count: 2, oldest_since: ago(1200) },
    residents_pending: { count: 1, oldest_since: ago(540) },
    reports_open: { count: 4, unsafe: 1 },
    jobs_today: { count: 23, in_progress: 4 },
    stages: { open: 5, scheduled: 6, in_progress: 4, completed: 2, cash_collected: 3, disputed: 1 },
    attention: [
      { id: ID, kind: 'unsafe', title: 'RP-0001 · unsafe', detail: 'DW-1 · Leak · Phase 6', since: ago(12) },
      { id: ID, kind: 'worker', title: 'Ali is waiting for review', detail: 'Worker application', since: ago(1200) },
    ],
  });
  assert.equal(d.workers.count, 2);
  assert.equal(d.reports.unsafe, 1);
  assert.equal(d.jobsToday.inProgress, 4);
  assert.equal(d.stages.cash_collected, 3);
  assert.equal(d.attention.length, 2);
});

test('garbage becomes zeros and an empty list, never an error', () => {
  for (const bad of [null, undefined, 'x', 5, [], { stages: 'no', attention: 'no' }, { workers_pending: { count: -3 }, reports_open: { count: 'many' } }]) {
    const d = parseDashboard(bad);
    assert.equal(d.workers.count, 0);
    assert.equal(d.reports.count, 0);
    assert.deepEqual(d.attention, []);
    assert.equal(d.stages.open, 0);
  }
});

test('attention items with a wrong kind, a missing field or a bad date are dropped, and the list is capped at 15', () => {
  const good = { id: ID, kind: 'stuck', title: 't', detail: 'd', since: ago(5) };
  const d = parseDashboard({
    attention: [
      { ...good, kind: 'hack' }, { ...good, id: '' }, { ...good, title: null }, { ...good, since: 'not a date' }, null, 'x',
      ...Array.from({ length: 20 }, () => good),
    ],
    attention_total: 20,
  });
  assert.equal(d.attention.length, 15);
  assert.equal(d.attentionTotal, 20);
  assert.equal(d.attention[0]?.priority, 'normal', 'an older reply without a priority gets the old order');
});

test('bars: relative to the biggest stage, a small count still shows, zero shows nothing', () => {
  assert.equal(barPercent(8, 8), 100);
  assert.equal(barPercent(4, 8), 50);
  assert.equal(barPercent(1, 100), 4);
  assert.equal(barPercent(0, 8), 0);
  assert.equal(barPercent(5, 0), 0);
  assert.equal(barPercent(500, 8), 100);
  assert.equal(maxStage({ open: 5, scheduled: 6, in_progress: 4, completed: 2, cash_collected: 3, disputed: 1, cancelled: 0, expired: 9 }), 9);
  assert.equal(maxStage({ open: 0, scheduled: 0, in_progress: 0, completed: 0, cash_collected: 0, disputed: 0, cancelled: 0, expired: 0 }), 0);
});

test('items open the right screen and an odd id never builds a link into an application', () => {
  const base = { title: 't', detail: '', since: ago(1) };
  assert.equal(attentionHref({ ...base, id: ID, kind: 'worker' }), `/workers/${ID}`);
  assert.equal(attentionHref({ ...base, id: ID, kind: 'resident' }), `/residents/${ID}`);
  assert.equal(attentionHref({ ...base, id: '../../x', kind: 'worker' }), '/jobs');
  assert.equal(attentionHref({ ...base, id: ID, kind: 'unsafe' }), `/reports/${ID}`);
  assert.equal(attentionHref({ ...base, id: ID, kind: 'report' }), `/reports/${ID}`);
  assert.equal(attentionHref({ ...base, id: '../x', kind: 'report' }), '/reports');
  assert.equal(attentionHref({ ...base, id: ID, kind: 'cancellation' }), '/jobs/cancellations');
  assert.equal(attentionHref({ ...base, id: ID, kind: 'stuck' }), `/jobs/${ID}`);
  assert.equal(attentionHref({ ...base, id: '../x', kind: 'stuck' }), '/jobs');
});

test('time wording', () => {
  assert.equal(agoText(ago(0), now), 'just now');
  assert.equal(agoText(ago(12), now), '12 min ago');
  assert.equal(agoText(ago(180), now), '3 h ago');
  assert.equal(agoText(ago(60 * 72), now), '3 d ago');
  assert.equal(agoText(null, now), '-');
  assert.equal(agoText(ago(-30), now), 'just now');
  assert.equal(oldestText(0, ago(100), now), null);
  assert.equal(oldestText(2, null, now), null);
  assert.equal(oldestText(2, ago(30), now), 'Oldest waiting 30 min', 'minutes in the first hour, not "under 1 h"');
  assert.equal(oldestText(2, ago(0), now), 'Oldest waiting just now');
  assert.equal(oldestText(2, ago(1200), now), 'Oldest waiting 20 h');
  assert.equal(oldestText(2, ago(60 * 72), now), 'Oldest waiting 3 d');
});

test('the date line is in Karachi time, even just before midnight UTC', () => {
  assert.equal(dateLine(new Date('2026-10-24T10:00:00Z')), 'Saturday, 24 October');
  assert.equal(dateLine(new Date('2026-10-24T20:30:00Z')), 'Sunday, 25 October'); // already the next day in Karachi (UTC+5)
});

test('the 0063 fields: period, high-priority reports, new stages, attention details, activity', () => {
  const d = parseDashboard({
    reports_open: { count: 4, unsafe: 1, high: 2 },
    stages: { open: 1, scheduled: 0, in_progress: 0, completed: 0, cash_collected: 0, disputed: 0, cancelled: 3, expired: 4 },
    period: { jobs_posted: 7, jobs_completed: 2, workers_registered: 1, residents_registered: 5, reports_filed: 3, reports_resolved: 1 },
    attention: [{ id: ID, kind: 'suspended_active', title: 'Ali is suspended but still has DW-1', detail: 'Leak', since: ago(60), ref: 'DW-1', person: 'Ali · for Sara', status: 'Scheduled', priority: 'high' }],
    attention_total: 1,
    activity: [
      { kind: 'job', link: 'job', link_id: ID, text: 'Job posted', ref: 'DW-1 · Leak', at: ago(3) },
      { kind: 'hack', link: 'job', link_id: ID, text: 'x', ref: '', at: ago(3) },
      { kind: 'job', link: 'elsewhere', link_id: ID, text: 'x', ref: '', at: ago(3) },
      { kind: 'job', link: 'job', link_id: ID, text: 'x', ref: '', at: 'yesterday' },
      { kind: 'account', link: 'user', link_id: ID, text: 'Worker suspended', at: ago(9) },
    ],
  });
  assert.equal(d.reports.high, 2);
  assert.equal(d.stages.cancelled, 3);
  assert.equal(d.stages.expired, 4);
  assert.deepEqual(d.period, { jobsPosted: 7, jobsCompleted: 2, workersRegistered: 1, residentsRegistered: 5, reportsFiled: 3, reportsResolved: 1 });
  assert.equal(d.attention[0]?.kind, 'suspended_active');
  assert.equal(d.attention[0]?.priority, 'high');
  assert.equal(d.attention[0]?.ref, 'DW-1');
  assert.equal(d.activity.length, 2, 'unknown kinds, unknown links and bad dates are dropped');
  assert.equal(d.activity[1]?.ref, '', 'a missing reference becomes empty');
});

test('the activity list is capped at 20 and a missing total never shows fewer than listed', () => {
  const a = { kind: 'job', link: 'job', link_id: ID, text: 't', ref: 'r', at: ago(1) };
  const d = parseDashboard({ activity: Array.from({ length: 30 }, () => a), attention: [{ id: ID, kind: 'stuck', title: 't', since: ago(1) }] });
  assert.equal(d.activity.length, 20);
  assert.equal(d.attentionTotal, 1);
});

test('stages: eight rows, and each opens a Jobs list with the same jobs', () => {
  assert.deepEqual(STAGE_ROWS.map((r) => r.key), ['open', 'scheduled', 'in_progress', 'completed', 'cash_collected', 'disputed', 'cancelled', 'expired']);
  assert.equal(stageHref('open'), '/jobs?stage=open');
  assert.equal(stageHref('scheduled'), '/jobs?stage=scheduled');
  assert.equal(stageHref('cash_collected'), '/jobs?stage=cash_collected');
  assert.equal(stageHref('in_progress'), '/jobs?status=in_progress');
  assert.equal(stageHref('expired'), '/jobs?status=expired');
});

test('the period: only four values, anything else is today', () => {
  assert.equal(parseRange('7d'), '7d');
  assert.equal(parseRange('90d'), '90d');
  assert.equal(parseRange('1y'), 'today');
  assert.equal(parseRange(undefined), 'today');
  assert.equal(parseRange(['7d']), 'today');
  assert.equal(rangeTitle('30d'), 'in the last 30 days');
});

test('activity items open the right screen and an odd id never builds a link', () => {
  assert.equal(activityHref({ link: 'worker', linkId: ID }), `/workers/${ID}`);
  assert.equal(activityHref({ link: 'resident', linkId: ID }), `/residents/${ID}`);
  assert.equal(activityHref({ link: 'job', linkId: ID }), `/jobs/${ID}`);
  assert.equal(activityHref({ link: 'report', linkId: ID }), `/reports/${ID}`);
  assert.equal(activityHref({ link: 'user', linkId: ID }), `/users/${ID}`);
  assert.equal(activityHref({ link: 'job', linkId: '../../x' }), '/dashboard');
  assert.equal(attentionHref({ id: ID, kind: 'suspended_active' }), `/jobs/${ID}`);
});

test('Show all / Show less: 5 rows first, everything when expanded, never past the total', async () => {
  const { SHOW_FIRST, visibleCount } = await import('./rules.ts');
  assert.equal(SHOW_FIRST, 5);
  assert.equal(visibleCount(8, false), 5);
  assert.equal(visibleCount(8, true), 8);
  assert.equal(visibleCount(3, false), 3, 'a short list is shown whole');
  assert.equal(visibleCount(0, false), 0);
  assert.equal(visibleCount(40, true), 40);
  assert.equal(visibleCount(40, false, 12), 12);
  assert.equal(visibleCount(-1, true), 0);
});

test('the dashboard folds its lists with the same ShowMore (5 first, Show all, Show less)', async () => {
  const { readFileSync } = await import('node:fs');
  const page = readFileSync(new URL('../../app/(portal)/dashboard/page.tsx', import.meta.url), 'utf8');
  const comp = readFileSync(new URL('../../components/ShowMore.tsx', import.meta.url), 'utf8');
  for (const noun of ['visits', 'items needing attention', 'stages', 'activity', 'events']) assert.ok(page.includes(`<ShowMore noun="${noun}"`), `${noun} list is folded`);
  assert.equal((page.match(/<ShowMore /g) ?? []).length, 5, 'exactly the five lists (the fifth is the sign-in code events, 0128)');
  assert.ok(comp.includes('Show less') && comp.includes('Show all'), 'both buttons exist');
});

// ---- Migration 0094: overdue visits, Today's operations, DHA fee snapshot --------------------------------------------------------
const fees = { generated: 410, waived: 50, waived_count: 1, collected: 250, collected_today: 220, collected_month: 220, credit: 40, awaiting: 80, awaiting_count: 2, outstanding: 70 };
const visit = (n: number, extra: Record<string, unknown> = {}) => ({ id: ID, code: `DW-${n}`, title: 'Tap', category: 'Plumbing', worker_name: 'Ali Raza', resident_name: 'Rida', start: ago(-60 * n), status: 'scheduled', ...extra });

test('an overdue attention item is accepted, opens the job and has its own chip', () => {
  const d = parseDashboard({ attention: [{ id: ID, kind: 'overdue', title: 'DW-1 is overdue', detail: 'Tap', since: ago(30), priority: 'normal', person: 'Ali · for Rida', status: 'Scheduled' }] });
  assert.equal(d.attention.length, 1);
  assert.equal(d.attention[0]?.kind, 'overdue');
  assert.equal(attentionHref({ id: ID, kind: 'overdue' }), `/jobs/${ID}`);
  assert.equal(attentionHref({ id: 'not-a-uuid', kind: 'overdue' }), '/jobs', 'an odd id never builds a link');
  assert.deepEqual(KIND_CHIP.overdue, { label: 'Overdue', tone: 'red' });
});

test('today\'s operations are parsed, the upcoming list keeps only good rows and at most 8', () => {
  const d = parseDashboard({
    today_ops: {
      scheduled_today: 5, in_progress: 2, completed_today: 3, overdue: 1, upcoming_total: 30,
      upcoming: [visit(1), { ...visit(2), id: '' }, { ...visit(3), code: null }, { ...visit(4), start: 'soon' }, null, 'x', ...Array.from({ length: 12 }, (_, i) => visit(5 + i))],
    },
  });
  assert.deepEqual([d.todayOps.scheduledToday, d.todayOps.inProgress, d.todayOps.completedToday, d.todayOps.overdue, d.todayOps.upcomingTotal], [5, 2, 3, 1, 30]);
  assert.equal(d.todayOps.upcoming.length, 8);
  assert.equal(d.todayOps.upcoming[0]?.code, 'DW-1');
  assert.equal(d.todayOps.upcoming[0]?.workerName, 'Ali Raza');
  assert.equal(d.todayOps.upcoming[0]?.residentName, 'Rida');
  assert.equal(upcomingHref({ id: ID }), `/jobs/${ID}`);
  assert.equal(upcomingHref({ id: 'x' }), '/jobs');
});

test('a reply from before migration 0094 gives zero operations and zero fees (the page still renders)', () => {
  const d = parseDashboard({ stages: { open: 1 } });
  assert.deepEqual(d.todayOps, { scheduledToday: 0, inProgress: 0, completedToday: 0, overdue: 0, upcomingTotal: 0, upcoming: [] });
  assert.equal(d.fees.collected, 0);
  assert.equal(d.fees.outstanding, 0);
  for (const bad of [null, 'x', { today_ops: 'no', fees: [] }, { today_ops: { scheduled_today: -4, upcoming: 'no' }, fees: { collected: 'lots', awaiting: -1 } }]) {
    const x = parseDashboard(bad);
    assert.equal(x.todayOps.scheduledToday, 0);
    assert.deepEqual(x.todayOps.upcoming, []);
    assert.equal(x.fees.collected, 0);
    assert.equal(x.fees.awaiting, 0);
  }
});

test('the fee snapshot is parsed and shown as four separate rows that add up', () => {
  const f = parseDashboard({ fees }).fees;
  assert.equal(f.collected, 250);
  assert.equal(f.credit, 40);
  assert.equal(f.awaitingCount, 2);
  const rows = feeRows(f);
  assert.deepEqual(rows.map((r) => r.key), ['collected', 'outstanding', 'awaiting', 'waived']);
  assert.deepEqual(rows.map((r) => r.amount), [250, 70, 80, 50]);
  assert.equal(rows[0]?.note, 'Rs 220 today · Rs 220 this month');
  assert.equal(rows[2]?.note, '2 payments to check');
  assert.equal(rows[3]?.note, '1 due waived by staff');
  // generated - waived = (collected - credit) + awaiting + outstanding
  assert.equal(f.generated - f.waived, f.collected - f.credit + f.awaiting + f.outstanding);
});

test('the collected figure says it is all time, so it is not mistaken for the Dues page month figure', () => {
  const rows = feeRows(parseDashboard({ fees }).fees);
  assert.equal(rows[0]?.label, 'Collected, all time');
  assert.match(rows[0]?.note ?? '', /this month/);
});

test('fee notes read well for zero and singular cases, and rupees get a thousands separator', () => {
  const none = feeRows(parseDashboard({}).fees);
  assert.equal(none[0]?.note, 'Confirmed by staff');
  assert.equal(none[2]?.note, '0 payments to check');
  assert.equal(feeRows(parseDashboard({ fees: { ...fees, awaiting_count: 1, waived_count: 3 } }).fees)[2]?.note, '1 payment to check');
  assert.equal(feeRows(parseDashboard({ fees: { ...fees, waived_count: 3 } }).fees)[3]?.note, '3 dues waived by staff');
  assert.equal(rs(1250), 'Rs 1,250');
  assert.equal(rs(0), 'Rs 0');
});

test('the new periods are known and the old ones are unchanged (migration 0103)', () => {
  assert.equal(parseRange('yesterday'), 'yesterday');
  assert.equal(parseRange('this_month'), 'this_month');
  assert.equal(parseRange('prev_month'), 'prev_month');
  assert.equal(parseRange('custom'), 'today', 'custom is not a preset: it needs dates');
  assert.equal(parseRange('Yesterday'), 'today');
  assert.deepEqual(RANGES.map((r) => r.key), ['today', 'yesterday', '7d', '30d', '90d', 'this_month', 'prev_month']);
  assert.equal(rangeTitle('yesterday'), 'yesterday');
  assert.equal(rangeTitle('prev_month'), 'last month');
  const jobs = Object.fromEntries(RANGES.map((r) => [r.key, r.jobs]));
  assert.equal(jobs['today'], 'Jobs today');
  assert.equal(jobs['7d'], 'Jobs posted, last 7 days', 'the wording of the old periods did not change');
  assert.equal(RANGES.find((r) => r.key === '90d')?.activity, 'Last 90 days');
});

test('real calendar dates only', () => {
  assert.equal(dayNumber('2026-12-05'), 20792);
  assert.equal(dayNumber('2026-02-30'), null);
  assert.equal(dayNumber('2026-13-01'), null);
  assert.equal(dayNumber('2024-02-29') !== null, true, 'a leap day is real');
  assert.equal(dayNumber('2025-02-29'), null, 'and only in a leap year');
  assert.equal(dayNumber('5/12/2026'), null);
  assert.equal(dayNumber(''), null);
  assert.equal(dayNumber(undefined), null);
  assert.equal(dayNumber(['2026-12-05']), null);
  assert.equal(dayText('2026-12-05'), '5 Dec 2026');
  assert.equal(dayText('2026-01-01'), '1 Jan 2026');
});

test('the custom range builds the period the database expects, and refuses bad input with a hint', () => {
  const ok = parseCustomRange('2026-12-01', '2026-12-05');
  assert.equal(ok.ok, true);
  if (ok.ok) {
    assert.equal(ok.rpc, 'custom:2026-12-01:2026-12-05');
    assert.equal(ok.title, 'from 1 Dec 2026 to 5 Dec 2026');
    assert.equal(ok.label, '1 Dec 2026 to 5 Dec 2026');
  }
  const one = parseCustomRange('2026-12-05', '2026-12-05');
  assert.equal(one.ok && one.title, 'on 5 Dec 2026', 'one day reads as one day');
  assert.equal(parseCustomRange('2025-01-01', '2025-12-31').ok, true, 'a whole year is allowed');
  const bad: [unknown, unknown, RegExp][] = [
    [undefined, undefined, /Choose a start date/],
    ['2026-12-01', '', /Choose a start date/],
    ['2026-02-30', '2026-03-01', /Choose a start date/],
    ['2026-12-05', '2026-12-01', /after the end date/],
    ['2019-12-01', '2019-12-31', /start from 1 Jan 2020/],
    ['2024-01-01', '2025-01-01', /at most one year/],
  ];
  for (const [f, t, hint] of bad) {
    const r = parseCustomRange(f, t);
    assert.equal(r.ok, false);
    if (!r.ok) assert.match(r.hint, hint);
  }
});

test('the Overdue visits card opens the Jobs overdue list, not an anchor on the same page', async () => {
  const { OVERDUE_HREF } = await import('./rules.ts');
  const { parseJobStage } = await import('../../lib/format.ts');
  assert.equal(OVERDUE_HREF, '/jobs?stage=overdue');
  assert.equal(parseJobStage('overdue'), 'overdue', 'the Jobs list accepts the overdue stage');
  assert.equal(parseJobStage('nonsense'), null);
  const page = (await import('node:fs')).readFileSync(new URL('../../app/(portal)/dashboard/page.tsx', import.meta.url), 'utf8');
  assert.ok(!/href="#attention"/.test(page), 'no card is a bare anchor to the same page');
  assert.ok(page.includes('OVERDUE_HREF'), 'the card uses the overdue link');
});

// 13 Dec 2026 (unslop pass on the dashboard, owner said yes).
test('stuck reasons read as words, never as database codes', () => {
  assert.equal(stuckReasonText('in_progress_not_completed'), 'Started, not finished');
  assert.equal(stuckReasonText('scheduled_not_started'), 'Visit time passed, not started');
  assert.equal(stuckReasonText('cash_not_recorded'), 'Finished, cash not recorded');
  assert.equal(stuckReasonText('no update'), 'No update');
  assert.equal(stuckReasonText(null), 'No update');
  assert.equal(stuckReasonText('some_new_reason'), 'Some new reason');
});

test('a stuck row reads "DW-2061 · wall panting" with the reason below, never "looks stuck"', () => {
  const v = attentionText({ kind: 'stuck', title: 'DW-2061 looks stuck', detail: 'wall panting · in_progress_not_completed', ref: 'DW-2061' });
  assert.deepEqual(v, { title: 'DW-2061 · wall panting', detail: 'Started, not finished' });
  const dots = attentionText({ kind: 'stuck', title: 'DW-1 looks stuck', detail: 'Fix · tap · scheduled_not_started', ref: '' });
  assert.deepEqual(dots, { title: 'DW-1 · Fix · tap', detail: 'Visit time passed, not started' });
  const other = attentionText({ kind: 'report', title: 'Report on DW-9', detail: 'poor work', ref: 'DW-9' });
  assert.deepEqual(other, { title: 'Report on DW-9', detail: 'poor work' });
});

test('only High and Urgent get a priority chip', () => {
  assert.equal(showsPriority('urgent'), true);
  assert.equal(showsPriority('high'), true);
  assert.equal(showsPriority('normal'), false);
  assert.equal(showsPriority('low'), false);
});

test('counts are singular at 1', () => {
  assert.equal(countText(1, 'job posted', 'jobs posted'), '1 job posted');
  assert.equal(countText(0, 'job posted', 'jobs posted'), '0 jobs posted');
  assert.equal(countText(3, 'report filed', 'reports filed'), '3 reports filed');
});

test('a fee dot is red only when money is outstanding', () => {
  assert.equal(feeDot('red', 0), '#B7C6D8');
  assert.equal(feeDot('red', 50), '#C0392B');
  assert.equal(feeDot('green', 360), '#0B3A73');
});

// 19 Dec 2026 (owner approved, migration 0127): the "Scheduled today" card opens a today-only list, and the two 30-day labels say what they mean.
test('the Scheduled today card opens the today-only Jobs list (0127), not every scheduled job', async () => {
  const { SCHEDULED_TODAY_HREF } = await import('./rules.ts');
  const { parseJobStage, JOB_STAGES } = await import('../../lib/format.ts');
  assert.equal(SCHEDULED_TODAY_HREF, '/jobs?stage=scheduled_today');
  assert.equal(parseJobStage('scheduled_today'), 'scheduled_today', 'the Jobs list accepts the stage');
  assert.match(JOB_STAGES.scheduled_today, /today/i);
  const page = (await import('node:fs')).readFileSync(new URL('../../app/(portal)/dashboard/page.tsx', import.meta.url), 'utf8');
  assert.match(page, /<Link[^>]*href=\{SCHEDULED_TODAY_HREF\}[^>]*>\s*<span>Scheduled today<\/span>/, 'the Scheduled today card uses the today link (the "rest are in Jobs" link under the upcoming list may still open all scheduled jobs)');
  // The migration file exists only in the monorepo; the standalone portal copy has no supabase folder.
  const sqlUrl = new URL('../../../../../supabase/migrations/20261219100000_admin_jobs_scheduled_today.sql', import.meta.url);
  const fsMod = await import('node:fs');
  if (fsMod.existsSync(sqlUrl)) {
    const sql = fsMod.readFileSync(sqlUrl, 'utf8');
    assert.match(sql, /Asia\/Karachi/, 'Karachi day boundaries');
    assert.match(sql, /scheduled_start >= v_today and j\.scheduled_start < v_tomorrow/, 'the same day window the dashboard card counts');
  }
});

test('the 30-day pills say which kind of 30 days: rolling on the dashboard, calendar days in Analytics', async () => {
  const dash = await import('./rules.ts');
  const ana = await import('../analytics/rules.ts');
  assert.equal(dash.RANGES.find((r) => r.key === '30d')?.label, 'Last 30 days (rolling)');
  assert.equal(ana.RANGES.find((r) => r.key === '30d')?.label, 'Last 30 calendar days');
});
