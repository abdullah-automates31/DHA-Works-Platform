import assert from 'node:assert/strict';
import { test } from 'node:test';
import { badgeText, EMPTY_COUNTS, parseNavCounts } from './counts.ts';

test('a badge is hidden at 0, shows the number up to 99, then 99+', () => {
  assert.equal(badgeText(0), null);
  assert.equal(badgeText(undefined), null);
  assert.equal(badgeText(-3), null);
  assert.equal(badgeText(1), '1');
  assert.equal(badgeText(99), '99');
  assert.equal(badgeText(100), '99+');
  assert.equal(badgeText(4520), '99+');
});

test('the counts are read from admin_nav_counts', () => {
  const c = parseNavCounts({ name: 'Staff One', workers: 2, residents: '1', cancellations: 1, reports: 2, unsafe_open: 1, requests: 1, dues: 3 });
  assert.deepEqual(c, { name: 'Staff One', workers: 2, residents: 1, cancellations: 1, reports: 2, unsafeOpen: 1, requests: 1, dues: 3 });
});

test('a failed or odd reply shows no badges instead of breaking the sidebar', () => {
  assert.deepEqual(parseNavCounts(null), EMPTY_COUNTS);
  assert.deepEqual(parseNavCounts([1, 2]), EMPTY_COUNTS);
  assert.deepEqual(parseNavCounts('x'), EMPTY_COUNTS);
  const odd = parseNavCounts({ workers: 'abc', reports: -2, dues: 2.7, name: '  ' });
  assert.equal(odd.workers, 0);
  assert.equal(odd.reports, 0);
  assert.equal(odd.dues, 2);
  assert.equal(odd.name, null);
});
