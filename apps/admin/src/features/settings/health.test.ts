// Crash reports and the health signals of System status (migrations 0126 and 0136).
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { parseClientErrors, parseSystemStatus } from './parse.ts';
import { cronSignal, errorKind, parseErrorApp, parseErrorDays, pushSignal } from './rules.ts';

const ROW = { id: 5, created_at: '2026-12-22T10:00:00Z', app: 'worker', kind: 'fatal', message: 'boom', stack: 'at Foo', route: '/job/1', app_version: '0.1.0', platform: 'android', variant: 'production', user_code: 'W-1042', user_role: 'worker', phone: '03001234567', full_name: 'Someone' };

test('crash list: good rows are kept, broken ones dropped, and nothing but code and role is taken over about the person', () => {
  const l = parseClientErrors({ total: 3, rows: [ROW, { id: 6, created_at: 'nope' }, null] });
  assert.equal(l?.total, 3);
  assert.equal(l?.rows.length, 1);
  assert.equal(l?.rows[0]?.userCode, 'W-1042');
  assert.ok(!JSON.stringify(l).includes('03001234567') && !JSON.stringify(l).includes('Someone'));
});

test('crash list: an empty period is a list with 0, a failed load is null (never "no crash reports")', () => {
  assert.deepEqual(parseClientErrors({ total: 0, rows: [] }), { total: 0, rows: [] });
  for (const bad of [null, undefined, 'x', [], {}, { total: 0 }, { rows: [] }, { total: '0', rows: [] }]) assert.equal(parseClientErrors(bad), null);
  const view = readFileSync(new URL('./ErrorsView.tsx', import.meta.url), 'utf8');
  assert.match(view, /parseClientErrors\(error \? null : data\)/);
  assert.match(view, /!list \? <LoadError \/>/);
});

test('crash filters: only the offered days and apps, anything else is the default', () => {
  assert.deepEqual(['1', '7', '30', '90'].map(parseErrorDays), [1, 7, 30, 90]);
  for (const bad of [undefined, '', '0', '365', 'abc', ['1']]) assert.equal(parseErrorDays(bad), 7);
  assert.equal(parseErrorApp('customer'), 'customer');
  for (const bad of [undefined, 'admin', '', ['worker']]) assert.equal(parseErrorApp(bad), null);
});

test('crash kinds are the three the database stores, in plain words', () => {
  assert.deepEqual(['render', 'js', 'fatal'].map((k) => errorKind(k).state), ['Error screen', 'Background error', 'App closed']);
  assert.equal(errorKind('new_one').state, 'new_one');
});

const job = { name: 'dw-x', lastRunAt: '2026-12-22T10:00:00Z', status: 'succeeded', active: true, failed24h: 0, late: false };
test('a scheduled job: the worst news wins, and a job that stopped is not "Succeeded"', () => {
  assert.equal(cronSignal(job).state, 'Succeeded');
  assert.deepEqual(cronSignal({ ...job, late: true }), { tone: 'red', state: 'Late' });
  assert.deepEqual(cronSignal({ ...job, active: false, late: true }), { tone: 'red', state: 'Switched off' });
  assert.equal(cronSignal({ ...job, status: 'failed', failed24h: 3 }).state, 'Failed');
  assert.deepEqual(cronSignal({ ...job, failed24h: 2 }), { tone: 'wait', state: '2 failed in 24 h' });
  assert.equal(cronSignal({ ...job, status: 'running' }).tone, 'gray');
  assert.equal(cronSignal({ ...job, status: null, lastRunAt: null, late: null }).state, 'No run yet');
});

test('pushes nobody will send any more are red even when it is one', () => {
  const p = { waiting24h: 0, waiting: 0, givenUp24h: 0, givenUp7d: 0, lastSentAt: null };
  assert.equal(pushSignal(p).tone, 'ok');
  assert.equal(pushSignal({ ...p, waiting: 3 }).tone, 'wait');
  assert.deepEqual(pushSignal({ ...p, waiting: 3, givenUp24h: 1 }), { tone: 'red', state: '1 not sent' });
});

test('a database without migration 0136 still shows what it knows, without inventing zeros', () => {
  const s = parseSystemStatus({ push: { waiting_24h: 4 }, cron: [{ name: 'dw-a', last_run_at: null, status: 'succeeded' }] });
  assert.equal(s?.push.givenUp24h, null);
  assert.equal(pushSignal(s!.push).state, '4 waiting');
  assert.equal(s?.cron?.[0]?.late, null);
  assert.equal(cronSignal(s!.cron![0]!).state, 'Succeeded');
});

// 22 Dec: the page waited for its slowest check, an idle Edge Function that needs 2 to 3 seconds to wake up.
test('system status: no check holds up the page, each one fills in on its own', () => {
  const view = readFileSync(new URL('./SystemView.tsx', import.meta.url), 'utf8');
  const page = view.slice(view.indexOf('export async function SystemView'));
  assert.doesNotMatch(page, /\breach\(|\.rpc\(|Promise\.all/);
  assert.equal((page.match(/\bawait\b/g) ?? []).length, 1, 'only the session check may be awaited here');
  assert.equal((view.match(/admin_system_status/g) ?? []).length, 1, 'the database is asked once');
});
