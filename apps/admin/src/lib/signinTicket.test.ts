import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { test } from 'node:test';
import { requestSigninTicket, TICKET_MESSAGES, ticketOutcome, ticketsEnabled } from './signinTicket.ts';

const answer = (status: number) => (async () => new Response('{}', { status })) as unknown as typeof fetch;
const deps = (f: typeof fetch) => ({ fetch: f, url: 'https://abcd.supabase.co', anonKey: 'anon' });

test('ticket mode is off unless the setting is exactly "on"', () => {
  for (const v of [undefined, '', 'off', 'ON', 'true', '1', 'yes', ' on']) assert.equal(ticketsEnabled(v), false, String(v));
  assert.equal(ticketsEnabled('on'), true);
});

test('what each status from the function means; anything unexpected is an error, never a pass', () => {
  assert.equal(ticketOutcome(200), 'ok');
  assert.equal(ticketOutcome(403), 'check_failed');
  assert.equal(ticketOutcome(429), 'limit');
  for (const s of [201, 204, 400, 401, 404, 500, 502, 0]) assert.equal(ticketOutcome(s), 'error', String(s));
});

test('the request goes to the function with the address and the token only, never a password', async () => {
  let seen: { url: string; init: RequestInit } | null = null;
  const f = (async (url: string, init: RequestInit) => { seen = { url, init }; return new Response('{}', { status: 200 }); }) as unknown as typeof fetch;
  assert.equal(await requestSigninTicket(deps(f), 'admin@x.io', 'tok'), 'ok');
  assert.equal(seen!.url, 'https://abcd.supabase.co/functions/v1/admin-signin-ticket');
  assert.deepEqual(JSON.parse(String(seen!.init.body)), { email: 'admin@x.io', turnstile: 'tok' });
  assert.equal(seen!.init.method, 'POST');
});

test('a missing or odd token is sent as an empty string (the function refuses it)', async () => {
  let body = '';
  const f = (async (_u: string, init: RequestInit) => { body = String(init.body); return new Response('{}', { status: 403 }); }) as unknown as typeof fetch;
  for (const t of [undefined, null, 5, {}]) {
    assert.equal(await requestSigninTicket(deps(f), 'a@x.io', t), 'check_failed');
    assert.equal(JSON.parse(body).turnstile, '');
  }
});

test('a network failure is an error, not a pass', async () => {
  const f = (async () => { throw new Error('down'); }) as unknown as typeof fetch;
  assert.equal(await requestSigninTicket(deps(f), 'a@x.io', 'tok'), 'error');
  assert.equal(await requestSigninTicket(deps(answer(500)), 'a@x.io', 'tok'), 'error');
});

test('the messages never say which check failed or whether an address exists', () => {
  for (const m of Object.values(TICKET_MESSAGES)) assert.ok(!/password|admin|account|exist|ticket/i.test(m), m);
});

test('the sign-in action uses the ticket path only when switched on, and then does not check Turnstile a second time', () => {
  const src = readFileSync(new URL('../app/signin/actions.ts', import.meta.url), 'utf8');
  const sign = src.slice(src.indexOf('export async function signInAction'), src.indexOf('export async function resendCodeAction'));
  assert.match(sign, /if \(ticketsEnabled\(process\.env\.ADMIN_SIGNIN_TICKETS\)\) \{[\s\S]*requestSigninTicket[\s\S]*\} else \{[\s\S]*verifyTurnstile/);
  const ticketBranch = sign.slice(sign.indexOf('if (ticketsEnabled'), sign.indexOf('} else {'));
  assert.ok(!ticketBranch.includes('verifyTurnstile'), 'a Turnstile token works once: only the function checks it in ticket mode');
  assert.ok(sign.indexOf('requestSigninTicket') < sign.indexOf('signInWithPassword'), 'the ticket is asked for BEFORE the password is sent');
  assert.ok(!/process\.env\.SUPABASE_SERVICE_ROLE_KEY/.test(src), 'no service role key in the portal');
});

test('the default is the old behaviour: the setting is not in the example file as "on"', { skip: !existsSync(new URL('../../../../.env.example', import.meta.url)) && 'the example file is outside the standalone portal' }, () => {
  const env = readFileSync(new URL('../../../../.env.example', import.meta.url), 'utf8');
  assert.ok(!/^ADMIN_SIGNIN_TICKETS=on/m.test(env));
});
