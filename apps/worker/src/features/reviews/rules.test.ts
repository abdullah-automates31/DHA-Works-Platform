import assert from 'node:assert/strict';
import { test } from 'node:test';

import { hireAgainPercent, mayHaveMore, monthLabel, PAGE_SIZE, parseMyReviews, scoreText } from './rules.ts';

const ROW = { id: 'r1', month: '2026-11-01', behaviour: 5, completeness: 4, quality: 5, score: '4.67', hire_again: true, category: 'Plumbing' };

test('reads the summary and the rows', () => {
  const out = parseMyReviews({
    summary: { count: 3, average: '4.10', behaviour: 4.5, completeness: 3.5, quality: 4, hire_again_yes: 2 },
    rows: [ROW],
  });
  assert.equal(out.summary.count, 3);
  assert.equal(out.summary.average, 4.1);
  assert.equal(out.summary.hireAgainYes, 2);
  assert.equal(out.rows.length, 1);
  assert.deepEqual(out.rows[0], { id: 'r1', month: '2026-11-01', behaviour: 5, completeness: 4, quality: 5, score: 4.67, hireAgain: true, category: 'Plumbing' });
});

test('privacy: only the known fields are copied, so a comment or a customer detail can never reach the screen', () => {
  const out = parseMyReviews({
    summary: { count: 1, average: 5, comment: 'SECRET', resident_name: 'Rida' },
    rows: [{ ...ROW, comment: 'SECRET', resident_id: 'x', resident_name: 'Rida Resident', phone: '0300', job_id: 'j', job_code: 'DW-1', title: 'Leaking tap', address: '12-C' }],
  });
  const text = JSON.stringify(out);
  for (const leak of ['SECRET', 'Rida', '0300', 'DW-1', 'Leaking', '12-C', 'resident', 'job_id']) assert.equal(text.includes(leak), false, leak);
  assert.deepEqual(Object.keys(out.rows[0]!).sort(), ['behaviour', 'category', 'completeness', 'hireAgain', 'id', 'month', 'quality', 'score']);
  assert.deepEqual(Object.keys(out.summary).sort(), ['average', 'behaviour', 'completeness', 'count', 'hireAgainYes', 'quality']);
});

test('bad rows are dropped and nothing crashes', () => {
  assert.deepEqual(parseMyReviews(null).rows, []);
  assert.deepEqual(parseMyReviews('x').rows, []);
  assert.equal(parseMyReviews({}).summary.count, 0);
  const out = parseMyReviews({
    rows: [{ ...ROW, id: 5 }, { ...ROW, month: 'Nov 2026' }, { ...ROW, behaviour: 9 }, { ...ROW, score: null }, { ...ROW, quality: 'x' }, ROW],
  });
  assert.equal(out.rows.length, 1);
  assert.equal(parseMyReviews({ summary: { count: -4, hire_again_yes: -1 } }).summary.count, 0);
});

test('the month shows as month and year only', () => {
  assert.equal(monthLabel('2026-11-01'), 'Nov 2026');
  assert.equal(monthLabel('2026-01-01'), 'Jan 2026');
  assert.equal(monthLabel('2026-12-31'), 'Dec 2026');
  assert.equal(monthLabel('2026-13-01'), '');
  assert.equal(monthLabel('garbage'), '');
});

test('score text and hire-again percentage', () => {
  assert.equal(scoreText(4.1), '4.1');
  assert.equal(scoreText(4), '4.0');
  assert.equal(scoreText(null), '-');
  assert.equal(hireAgainPercent({ count: 3, hireAgainYes: 2 }), 67);
  assert.equal(hireAgainPercent({ count: 4, hireAgainYes: 4 }), 100);
  assert.equal(hireAgainPercent({ count: 0, hireAgainYes: 0 }), null);
});

test('paging: a full page may have a next one', () => {
  assert.equal(mayHaveMore(PAGE_SIZE), true);
  assert.equal(mayHaveMore(PAGE_SIZE - 1), false);
  assert.equal(mayHaveMore(0), false);
});
