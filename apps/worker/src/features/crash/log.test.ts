import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

import { createLimiter, errorEntry, fromPending, MESSAGE_MAX, PENDING_STACK_MAX, sendErrorEntry, SESSION_MAX, STACK_MAX, toPending, type ErrorEntry, type ErrorLogClient } from './log.ts';

const ctx = { route: '/job/abc/status?x=1', version: '0.1.0', platform: 'android', variant: 'production' };

test('an error becomes a short entry with its stack, the screen and the build', () => {
  const error = new TypeError('Cannot read property "x" of undefined');
  const e = errorEntry(error, 'render', ctx, '\n    in JobScreen');
  assert.equal(e.kind, 'render');
  assert.equal(e.message, 'TypeError: Cannot read property "x" of undefined');
  assert.ok(e.stack?.includes('in JobScreen'), 'the component stack is added to the stack');
  assert.equal(e.route, '/job/abc/status', 'the query string is dropped');
  assert.deepEqual([e.version, e.platform, e.variant], ['0.1.0', 'android', 'production']);
});

test('odd errors and long texts are made safe', () => {
  assert.equal(errorEntry(null, 'js', { platform: 'android' }).message, 'Unknown error');
  assert.equal(errorEntry('plain   text\nthrown', 'js', { platform: 'android' }).message, 'plain text thrown');
  const big = new Error('m'.repeat(2000));
  big.stack = 's'.repeat(10000);
  const e = errorEntry(big, 'js', { platform: 'android' });
  assert.equal(e.message.length, MESSAGE_MAX);
  assert.equal(e.stack?.length, STACK_MAX);
  assert.equal(e.route, null);
});

test('each message is sent once per app start, and only so many in all', () => {
  const allow = createLimiter(3);
  assert.equal(allow('a'), true);
  assert.equal(allow('a'), false, 'a repeat is skipped');
  assert.equal(allow('b'), true);
  assert.equal(allow('c'), true);
  assert.equal(allow('d'), false, 'the cap is reached');
  assert.ok(SESSION_MAX >= 10);
});

test('a fatal error survives the restart, small enough for the secure store', () => {
  const big = new Error('boom');
  big.stack = 'x'.repeat(9000);
  const stored = toPending(errorEntry(big, 'fatal', ctx));
  assert.ok(stored.length < 2048, `stored ${stored.length} characters`);
  const back = fromPending(stored);
  assert.equal(back?.kind, 'fatal');
  assert.equal(back?.message, 'Error: boom');
  assert.equal(back?.stack?.length, PENDING_STACK_MAX);
  assert.equal(fromPending(null), null);
  assert.equal(fromPending('not json'), null);
  assert.equal(fromPending(JSON.stringify({ kind: 'weird', message: 'x', platform: 'android' })), null);
});

const entry: ErrorEntry = { kind: 'js', message: 'm', stack: null, route: null, version: null, platform: 'android', variant: null };
function client(signedIn: boolean, result: { error: { name?: string; message?: string } | null } | Error): ErrorLogClient {
  return {
    signedIn: () => Promise.resolve(signedIn),
    log: () => (result instanceof Error ? Promise.reject(result) : Promise.resolve(result)),
  };
}

test('sending: done when stored or refused for good, later when signed out or offline, never a throw', async () => {
  assert.equal(await sendErrorEntry(client(true, { error: null }), entry), 'done');
  assert.equal(await sendErrorEntry(client(false, { error: null }), entry), 'later');
  assert.equal(await sendErrorEntry(client(true, { error: { name: 'TypeError', message: 'Network request failed' } }), entry), 'later');
  assert.equal(await sendErrorEntry(client(true, new Error('boom')), entry), 'later');
  assert.equal(await sendErrorEntry(client(true, { error: { message: 'unknown error kind' } }), entry), 'done');
});

test('the app sends errors from the error screen, uncaught errors, and a fatal one kept from the last run', () => {
  const src = (p: string) => readFileSync(join(import.meta.dirname, '..', '..', p), 'utf8');
  assert.ok(src('components/CrashBoundary.tsx').includes("reportError(error, 'render'"), 'the error screen logs what it caught');
  assert.ok(src('app/_layout.tsx').includes('installGlobalErrorLogger()'), 'the root layout installs the global handler');
  assert.ok(src('app/(app)/_layout.tsx').includes('sendPendingError()'), 'the signed-in area sends a kept fatal error');
  assert.ok(src('lib/errorLog.ts').includes("rpc('log_client_error'"), 'to our own database, no third-party service');
});
