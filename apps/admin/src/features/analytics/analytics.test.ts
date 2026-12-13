import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import {
  bucketLabel,
  change,
  csvCell,
  csvFileName,
  duration,
  isDevData,
  karachiMonth,
  parseCustom,
  parseExportKind,
  parseExportRange,
  parseMonth,
  parseRange,
  parseSection,
  niceAxis,
  chartValue,
  seriesTotals,
  pct,
  shiftMonth,
  toCsv,
} from './rules.ts';
import { count, num, series } from './parse.ts';

test('sections and periods fall back to safe defaults', () => {
  assert.equal(parseSection('money'), 'money');
  assert.equal(parseSection('../etc'), 'overview');
  assert.equal(parseRange('12m'), '12m');
  assert.equal(parseRange('forever'), '30d');
});

test('custom periods are checked like the database does', () => {
  assert.deepEqual(parseCustom('2021-03-01', '2021-03-31'), { ok: true, rpc: 'custom:2021-03-01:2021-03-31', from: '2021-03-01', to: '2021-03-31' });
  assert.equal(parseCustom('2021-02-30', '2021-03-01').ok, false, 'impossible date');
  assert.equal(parseCustom('2019-12-31', '2020-01-02').ok, false, 'before 2020');
  assert.equal(parseCustom('2021-03-10', '2021-03-01').ok, false, 'start after end');
  assert.equal(parseCustom('2020-01-01', '2021-12-31').ok, true, '731 days is allowed');
  assert.equal(parseCustom('2020-01-01', '2022-01-01').ok, false, '732 days is not');
  assert.equal(parseCustom(undefined, '2021-01-01').ok, false);
});

test('months for the report', () => {
  const now = new Date('2026-12-09T05:00:00Z');
  assert.equal(karachiMonth(new Date('2026-11-30T19:30:00Z')), '2026-12', 'Karachi is 5 hours ahead: 30 Nov 19:30 UTC is already December');
  assert.equal(parseMonth('2026-11', now), '2026-11');
  assert.equal(parseMonth('2027-01', now), '2026-11', 'a future month becomes last month');
  assert.equal(parseMonth('2026-13', now), '2026-11');
  assert.equal(shiftMonth('2026-01', -1), '2025-12');
  assert.equal(shiftMonth('2026-12', 1), '2027-01');
});

test('change against the previous period: new instead of infinity', () => {
  assert.deepEqual(change(12, 10), { text: '+2 (+20%)', dir: 'up' });
  assert.deepEqual(change(5, 10), { text: '−5 (−50%)', dir: 'down' });
  assert.deepEqual(change(3, 0), { text: '+3, new', dir: 'up' });
  assert.deepEqual(change(4, 4), { text: 'No change', dir: 'flat' });
  assert.deepEqual(change(null, 4), { text: '', dir: 'none' });
});

test('durations, too few to measure, and percentages', () => {
  assert.equal(duration(null), 'Too few to measure');
  assert.equal(duration(600), '10 min');
  assert.equal(duration(27360), '7.6 h');
  assert.equal(duration(3 * 86400), '3 days');
  assert.equal(pct(3, 10), '30%');
  assert.equal(pct(1, 0), '–');
});

test('bucket labels', () => {
  assert.equal(bucketLabel('2021-03-01', 'day'), '1 Mar');
  assert.equal(bucketLabel('2021-03-01', 'week'), 'Week of 1 Mar');
  assert.equal(bucketLabel('2021-03-01', 'month'), 'Mar 2021');
});

test('development data is labelled only on the DEV project', () => {
  assert.equal(isDevData('https://xiozwoocisesgmegewww.supabase.co'), true);
  assert.equal(isDevData('https://someotherref.supabase.co'), false);
  assert.equal(isDevData(undefined), false);
});

test('CSV cells can never run as a spreadsheet formula', () => {
  for (const bad of ['=HYPERLINK("http://x")', '+1', '-2+3', '@SUM(A1)', '\tx', '\rx']) {
    assert.ok(csvCell(bad).replace(/^"/, '').startsWith("'"), `guarded: ${JSON.stringify(bad)}`);
  }
  assert.equal(csvCell('plain'), 'plain');
  assert.equal(csvCell('a,b'), '"a,b"');
  assert.equal(csvCell('say "hi"'), '"say ""hi"""');
  assert.equal(csvCell(null), '');
  assert.equal(csvCell(1500), '1500');
});

test('the CSV file has a byte-order mark, a header and CRLF lines', () => {
  const csv = toCsv([{ code: 'DW-1', name: 'علی' }, { code: 'DW-2', name: '=cmd' }]);
  assert.ok(csv.startsWith('﻿code,name\r\n'));
  assert.ok(csv.includes("DW-2,'=cmd\r\n"));
  assert.equal(toCsv([]), '﻿\r\n');
  assert.equal(toCsv([{ b: 2, a: 1, secret: 'x' }], ['a', 'b']), '﻿a,b\r\n1,2\r\n', 'database column order; an unnamed key is never written');
  assert.equal(csvFileName('jobs', '2021-03-01', '2021-03-31', true), 'dha-works-jobs-2021-03-01_to_2021-03-31-first-10000.csv');
});

test('export kinds and periods are allow-listed', () => {
  assert.equal(parseExportKind('payments'), 'payments');
  assert.equal(parseExportKind('phones'), null);
  assert.equal(parseExportRange('all'), 'all');
  assert.equal(parseExportRange('custom:2021-03-01:2021-03-31'), 'custom:2021-03-01:2021-03-31');
  assert.equal(parseExportRange('custom:2021-03-31:2021-03-01'), null);
  assert.equal(parseExportRange("30d'; drop"), null);
});

test('the JSON reader never throws on odd replies', () => {
  assert.equal(num({ a: { b: '4.50' } }, 'a', 'b'), 4.5);
  assert.equal(num({ a: 'x' }, 'a'), null);
  assert.equal(count(null, 'a'), 0);
  assert.deepEqual(series([{ b: '2021-03-01', posted: 2, junk: 'x' }, { nob: 1 }, 'bad']), [{ b: '2021-03-01', posted: 2, junk: null }]);
});

test('export links are plain download links, never prefetched Next links (a prefetch would spend the hourly limit)', () => {
  const page = readFileSync(new URL('../../app/(portal)/analytics/page.tsx', import.meta.url), 'utf8');
  assert.ok(!/<Link[^>]*analytics\/export/.test(page), 'no <Link> points at the export route');
  assert.ok(/<a [^>]*analytics\/export/.test(page), 'the export buttons are <a> elements');
});

test('chart axes use whole, round steps and fit the data', () => {
  assert.deepEqual(niceAxis(26), { top: 30, step: 10 });
  assert.deepEqual(niceAxis(3), { top: 4, step: 1 });
  assert.deepEqual(niceAxis(7), { top: 8, step: 2 });
  assert.deepEqual(niceAxis(410), { top: 500, step: 100 });
  assert.deepEqual(niceAxis(71070), { top: 80000, step: 20000 });
  for (const v of [5, 9, 11, 49, 51, 99, 101, 999, 12345]) {
    const a = niceAxis(v);
    assert.ok(a.top >= v && a.top / a.step <= 6 && Number.isInteger(a.step), `axis for ${v}: ${JSON.stringify(a)}`);
  }
});

// 13 Dec 2026: the jobs chart on DEV, 7 days to 13 Dec. The legend shows the period total, never the last bucket.
test('chart totals are the sum of every bucket, not the last one', () => {
  const rows = series([
    { b: '2026-12-07', posted: 0, completed: 0, cancelled: 1 },
    { b: '2026-12-08', posted: 0, completed: 0, cancelled: 0 },
    { b: '2026-12-12', posted: 4, completed: 2, cancelled: 0 },
    { b: '2026-12-13', posted: 0, completed: 0, cancelled: 0 },
  ]);
  assert.deepEqual(seriesTotals(rows, ['posted', 'completed', 'cancelled']), { posted: 4, completed: 2, cancelled: 1 });
  const last = rows[rows.length - 1];
  assert.notEqual(seriesTotals(rows, ['posted']).posted, chartValue(last?.posted));
});

test('a missing or broken bucket value counts as nothing', () => {
  assert.equal(chartValue(null), 0);
  assert.equal(chartValue(undefined), 0);
  assert.equal(chartValue(Number.NaN), 0);
  assert.equal(chartValue('7'), 0);
  assert.equal(chartValue(410.5), 410.5);
  assert.deepEqual(seriesTotals([{ b: 'x' }, { b: 'y', a: 3 }], ['a']), { a: 3 });
});
