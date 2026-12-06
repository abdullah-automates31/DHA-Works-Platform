import assert from 'node:assert/strict';
import { test } from 'node:test';
import { navActive } from './navActive.ts';

test('an entry is active on its page and the pages below it', () => {
  assert.equal(navActive('/jobs', '/jobs'), true);
  assert.equal(navActive('/jobs/abc', '/jobs'), true);
  assert.equal(navActive('/workers', '/jobs'), false);
});

test('Cancellations has its own entry: Jobs does not light up there', () => {
  assert.equal(navActive('/jobs/cancellations', '/jobs/cancellations'), true);
  assert.equal(navActive('/jobs/cancellations', '/jobs'), false);
  assert.equal(navActive('/jobs/cancellations/x', '/jobs'), false);
});

test('a job whose id starts like the word is still a job', () => {
  assert.equal(navActive('/jobs/cancellations-1', '/jobs'), true);
});
