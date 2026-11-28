import assert from 'node:assert/strict';
import { test } from 'node:test';

import { firstActivePage, nextActivePage } from './activePaging.ts';

const cards = (n: number) => Array.from({ length: n }, (_, i) => ({ id: `j${i + 1}` }));

test('three jobs: all shown and no Show more (the bug on 28 Nov)', () => {
  const page = firstActivePage(cards(3), 10);
  assert.equal(page.jobs.length, 3);
  assert.equal(page.hasMore, false);
});

test('exactly ten jobs: all shown and no Show more', () => {
  const page = firstActivePage(cards(10), 10);
  assert.equal(page.jobs.length, 10);
  assert.equal(page.hasMore, false);
});

test('fifteen jobs: ten shown, Show more brings the other five', () => {
  const first = firstActivePage(cards(15), 10);
  assert.equal(first.jobs.length, 10);
  assert.equal(first.hasMore, true);
  const second = nextActivePage(first, 10);
  assert.equal(second.jobs.length, 15);
  assert.equal(second.hasMore, false);
  assert.deepEqual(second.jobs.map((j) => j.id), cards(15).map((j) => j.id), 'same order, nothing repeated');
});

test('twenty-five jobs: ten, then twenty, then all', () => {
  const first = firstActivePage(cards(25), 10);
  const second = nextActivePage(first, 10);
  const third = nextActivePage(second, 10);
  assert.deepEqual([first.jobs.length, second.jobs.length, third.jobs.length], [10, 20, 25]);
  assert.deepEqual([first.hasMore, second.hasMore, third.hasMore], [true, true, false]);
});

test('a reload keeps as many cards as the worker had opened', () => {
  const reloaded = firstActivePage(cards(25), 20);
  assert.equal(reloaded.jobs.length, 20);
  assert.equal(reloaded.consumed, 20);
  assert.equal(reloaded.hasMore, true);
});

test('no jobs at all', () => {
  const page = firstActivePage([], 10);
  assert.deepEqual(page, { jobs: [], rest: [], hasMore: false, consumed: 0 });
});
