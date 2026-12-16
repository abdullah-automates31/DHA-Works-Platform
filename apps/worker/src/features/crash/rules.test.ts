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

test('crash report: note, error and version in one message within the database limits', async () => {
  const { crashReport, CRASH_REPORT_SUBJECT } = await import('./rules.ts');
  const r = crashReport({ note: '  I tapped Start job ', error: new Error('boom\n  at x'), version: '1.0.0', platform: 'android' });
  assert.equal(r.subject, CRASH_REPORT_SUBJECT);
  assert.ok(r.subject.length >= 3 && r.subject.length <= 80);
  assert.match(r.body, /What I was doing: I tapped Start job/);
  assert.match(r.body, /Error: boom at x/);
  assert.match(r.body, /App version 1\.0\.0 on android/);
  const empty = crashReport({ note: '', error: null, version: null, platform: 'android' });
  assert.ok(empty.body.length >= 5);
  assert.match(empty.body, /no note/);
  const huge = crashReport({ note: 'n'.repeat(5000), error: new Error('e'.repeat(5000)), version: '1', platform: 'android' });
  assert.ok(huge.body.length <= 1000, 'never over the 1000-character limit of submit_support_request');
});

test('crash report: signed out, limits and network become plain outcomes, never a throw', async () => {
  const { sendCrashReport } = await import('./rules.ts');
  const input = { note: '', error: new Error('x'), version: '1', platform: 'android' };
  const ok = { signedIn: async () => true, send: async () => ({ error: null }) };
  assert.equal(await sendCrashReport(ok, input), 'sent');
  assert.equal(await sendCrashReport({ ...ok, signedIn: async () => false }, input), 'signedOut');
  assert.equal(await sendCrashReport({ ...ok, send: async () => ({ error: { message: 'you already have 3 open messages; wait' } }) }, input), 'tooMany');
  assert.equal(await sendCrashReport({ ...ok, send: async () => ({ error: { message: 'you sent 5 messages today' } }) }, input), 'tooMany');
  assert.equal(await sendCrashReport({ ...ok, send: async () => { throw new Error('offline'); } }, input), 'network');
  assert.equal(await sendCrashReport({ ...ok, send: async () => ({ error: { message: 'something else' } }) }, input), 'failed');
});

test('the error screen offers Report this problem and sends it as a support message', () => {
  const screen = read('components/CrashBoundary.tsx');
  assert.match(screen, /t\('crash\.report'\)/);
  assert.match(screen, /submit_support_request/);
});
