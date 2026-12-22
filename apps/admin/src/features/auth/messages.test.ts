import assert from 'node:assert/strict';
import { test } from 'node:test';
import { cleanCode, cleanEmail, codeMessage, GENERIC_SIGN_IN_ERROR, sendMessage, SIGN_IN_UNAVAILABLE, signInErrorMessage, validPassword } from './messages.ts';

test('a server fault at sign-in is not called a wrong password; every refusal keeps the one vague message', () => {
  for (const status of [undefined, null, 0, 500, 503]) assert.equal(signInErrorMessage({ status }), SIGN_IN_UNAVAILABLE);
  for (const status of [400, 401, 403, 422, 429]) assert.equal(signInErrorMessage({ status }), GENERIC_SIGN_IN_ERROR);
});

test('emails are trimmed and lower-cased; junk and oversize values are refused', () => {
  assert.equal(cleanEmail('  Staff@DHA-Works.Example '), 'staff@dha-works.example');
  for (const bad of ['', 'a', 'a@b', 'a b@c.de', '@x.com', 'a@@b.com', null, undefined, 5, {}, 'x'.repeat(250) + '@a.bc']) {
    assert.equal(cleanEmail(bad), null, String(bad));
  }
});

test('passwords are only length-checked, never altered', () => {
  assert.equal(validPassword(' spaced pass '), true);
  for (const bad of ['', null, undefined, 1, 'x'.repeat(201)]) assert.equal(validPassword(bad), false);
});

test('a code is exactly six digits, spaces ignored', () => {
  assert.equal(cleanCode('482 913'), '482913');
  for (const bad of ['12345', '1234567', 'abcdef', '12345a', '', null, 123456, '١٢٣٤٥٦']) assert.equal(cleanCode(bad), null, String(bad));
});

test('every code status has a message and unknown ones are treated as wrong', () => {
  assert.match(codeMessage('locked'), /Too many/);
  assert.match(codeMessage('expired'), /expired/);
  assert.match(codeMessage('none'), /no open code/);
  assert.match(codeMessage('wrong'), /not right/);
  assert.match(codeMessage('ok'), /not right/); // 'ok' never reaches here; if it did it must not read as success
  assert.match(codeMessage(undefined), /not right/);
});

test('send errors never reveal whether an account exists', () => {
  assert.match(sendMessage(429), /Wait a minute/);
  assert.match(sendMessage(403), /Sign in again/);
  assert.match(sendMessage(502), /could not be sent/);
  assert.doesNotMatch(sendMessage(403) + sendMessage(502), /admin account|not an admin/i);
});
