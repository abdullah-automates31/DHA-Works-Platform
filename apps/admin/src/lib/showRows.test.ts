import assert from 'node:assert/strict';
import { test } from 'node:test';
import { LIST_FIRST, showRowsLabel, visibleRowCount } from './showRows.ts';

test('lists show 10 rows first', () => {
  assert.equal(LIST_FIRST, 10);
  assert.equal(visibleRowCount(25, false), 10);
});

test('Show all opens every row, Show less goes back to 10', () => {
  assert.equal(visibleRowCount(25, true), 25);
  assert.equal(visibleRowCount(25, false), 10);
});

test('a short list shows everything and has no button', () => {
  assert.equal(visibleRowCount(7, false), 7);
  assert.equal(visibleRowCount(10, false), 10);
  assert.equal(showRowsLabel(10, false), null);
  assert.equal(showRowsLabel(0, false), null);
  assert.equal(showRowsLabel(10, true), null);
});

test('the button says how many are hidden, then Show less', () => {
  assert.equal(showRowsLabel(25, false), 'Show all (15 more)');
  assert.equal(showRowsLabel(11, false), 'Show all (1 more)');
  assert.equal(showRowsLabel(25, true), 'Show less');
});

test('odd numbers never break it', () => {
  assert.equal(visibleRowCount(-3, false), 0);
  assert.equal(visibleRowCount(5, false, -1), 0);
});
