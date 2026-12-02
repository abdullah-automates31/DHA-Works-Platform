import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

import { CRASH_TEST_GAP_MS, CRASH_TEST_TAPS, crashTestAllowed, nextTapCount } from './rules.ts';

const SRC = join(import.meta.dirname, '..', '..');
const read = (path: string) => readFileSync(join(SRC, path), 'utf8');

test('quick taps count up, a pause starts again', () => {
  let count = 0;
  let last: number | null = null;
  for (let i = 0; i < CRASH_TEST_TAPS; i++) {
    const now = 1000 + i * 300;
    count = nextTapCount(count, last, now);
    last = now;
  }
  assert.equal(count, CRASH_TEST_TAPS);
  assert.equal(nextTapCount(count, last, (last ?? 0) + CRASH_TEST_GAP_MS + 1), 1);
  assert.equal(nextTapCount(5, null, 10), 1);
});

test('only the development build has the crash test', () => {
  assert.equal(crashTestAllowed('development'), true);
  assert.equal(crashTestAllowed('production'), false);
  assert.equal(crashTestAllowed(undefined), false);
});

test('the whole app sits inside the error screen and the missing-config screen', () => {
  const layout = read('app/_layout.tsx');
  assert.ok(layout.includes('<CrashBoundary>'), 'the root layout wraps the app in CrashBoundary');
  assert.ok(layout.includes('env.isConfigured'), 'the root layout checks the server config');
  assert.ok(layout.includes('<ConfigMissing'), 'a build without server config shows ConfigMissing, not a broken sign-in');
});

test('the crash test is reachable only through the guarded Settings row', () => {
  const settings = read('app/(app)/settings.tsx');
  assert.ok(settings.includes('crashTestAllowed('), 'Settings checks the build variant before arming the crash test');
});
