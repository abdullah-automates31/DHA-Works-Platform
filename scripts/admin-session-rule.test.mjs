// OWNER RULE (changed by the owner in chat, 6 Dec 2026): an admin sign-in lasts 2 days (48 hours) after the emailed code, then the admin
// signs in again with a new emailed code. Before that (14 Nov to 6 Dec) the rule was "until sign-out"; the owner reversed it. The limit is
// enforced in the database (is_admin() and admin_fresh() both compare verified_at with private.admin_session_max_age()), not in a cookie.
// There is still NO idle logout in the portal. This test reads the migrations in order and the portal source and FAILS if the limit
// is dropped, changed to another length, or an idle logout is turned on. If the owner changes the rule again, the owner says so in
// chat; change this test, CLAUDE.md "Hard rules", the docs and the memory together.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const dir = join(root, 'supabase', 'migrations');
const files = readdirSync(dir).filter((f) => f.endsWith('.sql')).sort();

/** The body of the NEWEST definition of a function, by name and a marker after the name (e.g. "()" or "(p_minutes"). */
function newestBody(name, marker) {
  const re = new RegExp(`create\\s+(?:or\\s+replace\\s+)?function\\s+${name.replace('.', '\\.')}\\s*\\(${marker.replace('(', '').replace(')', '')}[\\s\\S]*?\\$([a-z_]*)\\$([\\s\\S]*?)\\$\\1\\$`, 'gi');
  let body = null;
  let from = null;
  for (const f of files) {
    const sql = readFileSync(join(dir, f), 'utf8');
    let m;
    while ((m = re.exec(sql))) { body = m[2]; from = f; }
  }
  assert.ok(body, `no definition of ${name} found`);
  return { body, from };
}

const RULE = 'OWNER RULE (6 Dec 2026): an admin sign-in lasts 2 days after the emailed code, enforced in the database. See CLAUDE.md "Hard rules".';
const LIMIT = /v\.verified_at\s*>\s*now\(\)\s*-\s*private\.admin_session_max_age\(\)/i;

test('public.is_admin() ends a verification after the session limit', () => {
  const { body, from } = newestBody('public.is_admin', '');
  assert.match(body, LIMIT, `${RULE} Newest definition: ${from}`);
});

test('private.admin_fresh() ends a verification after the session limit', () => {
  const { body, from } = newestBody('private.admin_fresh', 'p_minutes');
  assert.match(body, LIMIT, `${RULE} Newest definition: ${from}`);
});

test('the session limit is exactly 2 days', () => {
  const { body, from } = newestBody('private.admin_session_max_age', '');
  assert.match(body, /interval\s+'2 days'/i, `${RULE} Newest definition: ${from}`);
});

test('no migration after the limit was set drops it', () => {
  // The newest migration that mentions the helper must define it (not drop it).
  let last = null;
  for (const f of files) {
    const sql = readFileSync(join(dir, f), 'utf8');
    if (/admin_session_max_age/i.test(sql)) last = { f, sql };
  }
  assert.ok(last, 'the session limit helper exists');
  assert.equal(/drop\s+function\s+(?:if\s+exists\s+)?private\.admin_session_max_age/i.test(last.sql), false, `${RULE} ${last.f} drops the helper`);
});

test('the portal has no idle logout by default (the 2-day limit is the only time limit)', () => {
  const idle = readFileSync(join(root, 'apps', 'admin', 'src', 'lib', 'idle.ts'), 'utf8');
  assert.match(idle, /export const IDLE_LIMIT_MS\s*=\s*Number\.POSITIVE_INFINITY/, RULE);
});

test('the portal never states another expiry length', () => {
  const targets = ['src/lib/auth.ts', 'src/app/signin/code/CodeForm.tsx', 'src/app/signin/code/page.tsx'];
  for (const t of targets) {
    const text = readFileSync(join(root, 'apps', 'admin', t), 'utf8');
    assert.equal(/lasts\s+\d+\s+hours|\b12 hours\b/i.test(text), false, `${RULE} Found wrong expiry wording in apps/admin/${t}`);
  }
});

test('signing out ends the session on the server, on every device (16 Dec, shared office computers)', () => {
  const actions = readFileSync(join(root, 'apps', 'admin', 'src', 'app', 'signin', 'actions.ts'), 'utf8');
  const body = actions.slice(actions.indexOf('export async function signOutAction'));
  assert.match(body.slice(0, 900), /signOut\(\{ scope: 'global' \}\)/, 'signOutAction must end every session on the server');
});

test('Settings > Security describes the rule as it is (2 days, no idle logout)', () => {
  const view = readFileSync(join(root, 'apps', 'admin', 'src', 'features', 'settings', 'SettingsView.tsx'), 'utf8');
  assert.match(view, /A sign-in lasts 2 days after the emailed code/);
  assert.equal(/stays signed in until they sign out/.test(view), false, 'old "until they sign out" wording is back');
});
