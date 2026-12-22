import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { missingOrThrow, parseStatus, statusFailure } from './status.ts';

test('only "no such ..." from the database means not found; every other failure is thrown', () => {
  for (const message of ['no such job', 'no such case', 'no such user', 'no such application']) assert.equal(missingOrThrow({ code: 'P0001', message }), null);
  for (const e of [{ code: '57014', message: 'canceling statement due to statement timeout' }, { code: '', message: 'fetch failed' }, { code: '42501', message: 'not available' }, { code: 'P0001', message: 'something else' }, { code: '42883', message: 'no such function' }, {}]) {
    assert.throws(() => missingOrThrow(e), /could not be loaded/);
  }
});

test('the error page asks the server again (retry), and a failed detail read is never shown as "not found"', () => {
  const page = readFileSync(new URL('../app/error.tsx', import.meta.url), 'utf8');
  assert.match(page, /onClick=\{\(\) => retry\(\)\}/);
  for (const f of ['jobs', 'reports', 'users', 'verification']) assert.match(readFileSync(new URL(`../features/${f}/queries.ts`, import.meta.url), 'utf8'), /error \? missingOrThrow\(error\)/, f);
});

test('only the two known statuses are trusted', () => {
  assert.equal(parseStatus('verified'), 'verified');
  assert.equal(parseStatus('needs_code'), 'needs_code');
  assert.equal(parseStatus('admin'), 'not_admin');
  assert.equal(parseStatus(null), 'not_admin');
});

test('a failed status check is not the same as "not an admin"', () => {
  assert.equal(statusFailure(null), null);
  assert.equal(statusFailure(undefined), null);
  assert.equal(statusFailure({ code: 'PGRST301' }), 'signin'); // JWT expired or rejected
  assert.equal(statusFailure({ code: '42501' }), 'signin'); // permission denied
  assert.equal(statusFailure({ code: '28000' }), 'signin'); // not signed in
  assert.equal(statusFailure({ code: '57014' }), 'unavailable'); // timeout
  assert.equal(statusFailure({ code: '' }), 'unavailable'); // network failure, no code
  assert.equal(statusFailure({}), 'unavailable');
});
