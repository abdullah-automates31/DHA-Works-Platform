// Drill for the admin sign-in ticket hook (migration 0129, docs/ADMIN-SIGNIN-TICKET-PLAN.md section 5). HOSTED TEST PROJECT ONLY.
//
// Needs the Custom Access Token hook switched ON in the TEST project (dashboard: Authentication, Hooks, Custom Access Token,
// public.custom_access_token_hook). Without it the first check stops the run and says so; nothing is changed in that case.
// Run: node scripts/challenge-signin-ticket-hosted.cjs
//
// It signs in through Supabase's real auth address with fake accounts (the public fake admin from supabase/dev/seed_local_admin.sql,
// plus a fake worker and resident created here). The "ticket" step is the same database call the Edge Function makes after
// Cloudflare has approved the visitor (service role, admin_signin_ticket_issue); the real Turnstile path is a manual portal check.
// Keys are read in memory by scripts/lib/hosted-test.cjs and never printed. It refuses DEV and any non-test project.
const fs = require('fs');
const h = require('./lib/hosted-test.cjs').hostedContext();
const { url: URL, anon: ANON, service: SVC, scalar: sql } = h;

const ADMIN = { id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', email: 'admin@dha-local.test', password: 'LocalAdmin#2026' };
const WORKER = { id: 'cccccccc-0000-4000-8000-0000000000a1', email: 'ticket.worker@dha-local.test', password: 'FakeWorker#2026' };
const RESIDENT = { id: 'cccccccc-0000-4000-8000-0000000000a2', email: 'ticket.resident@dha-local.test', password: 'FakeResident#2026' };

let pass = 0, fail = 0;
const check = (ok, name, extra = '') => { ok ? pass++ : fail++; console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? '  [' + extra + ']' : ''}`); };

async function call(path, { key = ANON, token, method = 'POST', body } = {}) {
  const r = await fetch(URL + path, { method, headers: { apikey: key, authorization: `Bearer ${token || key}`, 'content-type': 'application/json' }, body: body === undefined ? undefined : JSON.stringify(body) });
  const t = await r.text();
  let j; try { j = JSON.parse(t); } catch { j = t; }
  return { status: r.status, body: j };
}
const signIn = (u) => call('/auth/v1/token?grant_type=password', { body: { email: u.email, password: u.password } });
const issueTicket = (email) => call('/rest/v1/rpc/admin_signin_ticket_issue', { key: SVC, body: { p_email: email } });
const ok = (r) => r.status === 200 && !!r.body.access_token;
const refusedByHook = (r) => !r.body?.access_token && r.status >= 400 && /admin portal/i.test(JSON.stringify(r.body));
const openTickets = (email) => Number(sql(`select count(*) from public.admin_signin_tickets where used_at is null and expires_at > now() and email_hash = encode(extensions.digest(convert_to('${email}', 'utf8'), 'sha256'), 'hex')`));
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

function seedPasswordUser(u, role, name) {
  sql(`insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at, encrypted_password, created_at, updated_at, raw_app_meta_data, raw_user_meta_data, confirmation_token, recovery_token, email_change_token_new, email_change, email_change_token_current, reauthentication_token, phone_change, phone_change_token)
    values ('${u.id}', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '${u.email}', now(), extensions.crypt('${u.password}', extensions.gen_salt('bf')), now(), now(), '{"provider":"email","providers":["email"]}', '{}', '', '', '', '', '', '', '', '')
    on conflict (id) do update set encrypted_password = excluded.encrypted_password, email_confirmed_at = now(), updated_at = now();
    insert into auth.identities (id, user_id, provider_id, provider, identity_data, last_sign_in_at, created_at, updated_at)
    values (gen_random_uuid(), '${u.id}', '${u.id}', 'email', '{"sub":"${u.id}","email":"${u.email}","email_verified":true}', now(), now(), now()) on conflict do nothing;
    insert into public.profiles (id, role, full_name, email, verification_status, account_status) values ('${u.id}', '${role}', '${name}', '${u.email}', 'approved', 'active')
    on conflict (id) do update set role = '${role}', account_status = 'active', verification_status = 'approved';`);
}
const clearTickets = () => sql(`delete from public.admin_signin_tickets where email_hash in (${[ADMIN, WORKER, RESIDENT].map((u) => `encode(extensions.digest(convert_to('${u.email}', 'utf8'), 'sha256'), 'hex')`).join(',')}); select 1`);

(async () => {
  console.log('test project', h.ref);
  sql(fs.readFileSync('supabase/dev/seed_local_admin.sql', 'utf8'));
  seedPasswordUser(WORKER, 'worker', 'Ticket Worker [FAKE]');
  seedPasswordUser(RESIDENT, 'resident', 'Ticket Resident [FAKE]');
  clearTickets();

  console.log('--- 0. Is the hook switched on in the TEST project?');
  const probe = await signIn(ADMIN);
  if (ok(probe)) {
    console.log('STOP: the admin signed in with NO ticket, so the hook is not switched on in this project. Nothing was changed. Enable it (Authentication, Hooks, Custom Access Token, public.custom_access_token_hook) and run again.');
    process.exit(2);
  }
  check(refusedByHook(probe), 'R2 direct admin password sign-in with NO ticket is refused with the plain message', `status ${probe.status}`);
  // Known and accepted: Supabase Auth rolls back the hook's own database writes when the hook refuses a sign-in, so NO audit row is kept
  // for a refusal in a real sign-in (the pgTAP test, which calls the function directly, does see it). Refusals show in the Auth logs (403).

  console.log('--- A. Ticket: single use, bound to the address, 60 seconds');
  check((await issueTicket(ADMIN.email)).body === 'ok', 'T1 a ticket is issued (the step the Edge Function does after Turnstile)');
  const s1 = await signIn(ADMIN);
  check(ok(s1), 'R1 admin signs in with a live ticket', `status ${s1.status}`);
  check(refusedByHook(await signIn(ADMIN)), 'R3 the same ticket cannot be used a second time');
  check((await issueTicket(WORKER.email)).body === 'ok', 'T2 a ticket for ANOTHER address');
  check(refusedByHook(await signIn(ADMIN)), 'R3b another address\'s ticket does not let the admin in');
  clearTickets();
  await issueTicket(ADMIN.email);
  sql(`update public.admin_signin_tickets set expires_at = now() - interval '1 second' where email_hash = encode(extensions.digest(convert_to('${ADMIN.email}', 'utf8'), 'sha256'), 'hex'); select 1`);
  check(refusedByHook(await signIn(ADMIN)), 'R4 an expired ticket is refused');

  console.log('--- B. Everyone else is untouched, and uses up nothing');
  clearTickets();
  await issueTicket(ADMIN.email);
  const w = await signIn(WORKER);
  check(ok(w), 'R5 a worker password sign-in works', `status ${w.status}`);
  const r = await signIn(RESIDENT);
  check(ok(r), 'R6 a resident password sign-in works', `status ${r.status}`);
  check(openTickets(ADMIN.email) === 1, 'R5b and the admin\'s ticket is still unused');

  console.log('--- C. A signed-in admin keeps working without a ticket');
  clearTickets();
  await issueTicket(ADMIN.email);
  const s2 = await signIn(ADMIN);
  check(ok(s2), 'C0 (setup) admin signed in with a ticket');
  clearTickets();
  const ref = await call('/auth/v1/token?grant_type=refresh_token', { body: { refresh_token: s2.body.refresh_token } });
  check(ok(ref), 'R7 token refresh works with no ticket', `status ${ref.status}`);

  console.log('--- D. Password reset (recovery) and magic link are not blocked');
  const rec = await call('/auth/v1/admin/generate_link', { key: SVC, body: { type: 'recovery', email: ADMIN.email } });
  const recToken = rec.body?.hashed_token;
  if (recToken) {
    const v = await call('/auth/v1/verify', { body: { type: 'recovery', token_hash: recToken } });
    check(ok(v), 'R8 a recovery link signs the admin in with no ticket', `status ${v.status}`);
  } else check(false, 'R8 (setup) could not generate a recovery link', JSON.stringify(rec.body).slice(0, 100));
  const ml = await call('/auth/v1/admin/generate_link', { key: SVC, body: { type: 'magiclink', email: ADMIN.email } });
  if (ml.body?.hashed_token) {
    const v = await call('/auth/v1/verify', { body: { type: 'magiclink', token_hash: ml.body.hashed_token } });
    check(ok(v), 'R8b a magic link signs the admin in with no ticket', `status ${v.status}`);
  } else check(false, 'R8b (setup) could not generate a magic link', JSON.stringify(ml.body).slice(0, 100));

  console.log('--- E. The rest of the portal rules still hold');
  clearTickets();
  await issueTicket(ADMIN.email);
  const s3 = await signIn(ADMIN);
  const st = await call('/rest/v1/rpc/admin_session_status', { token: s3.body.access_token, body: {} });
  check(st.body === 'needs_code', 'E1 a ticket sign-in is still only a password session: the emailed code is still required', String(st.body));

  clearTickets();
  console.log(`\n${pass} passed, ${fail} failed`);
  process.exit(fail ? 1 : 0);
})().catch((e) => { console.error('ERROR', e.message); process.exit(3); });
