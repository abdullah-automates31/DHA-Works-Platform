// OWNER RULE (hard-coded 5 Dec 2026): an admin sign-in lasts until the admin signs out. No expiry, no maximum age, no idle logout.
// This test reads the migrations in order and the portal source, and FAILS if anyone re-adds an age check or an idle limit.
// If the owner ever changes this rule, the owner says so in chat; change this test, CLAUDE.md "Hard rules" and the memory together.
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

const FORBIDDEN = /verified_at|fresh_at|now\s*\(|current_timestamp|interval|max_age/i;
const RULE = 'OWNER RULE: an admin sign-in lasts until sign-out. Do not add an expiry, a maximum age or an idle timeout (see CLAUDE.md "Hard rules").';

test('public.is_admin() has no age or time check', () => {
  const { body, from } = newestBody('public.is_admin', '');
  assert.equal(FORBIDDEN.test(body), false, `${RULE} Newest definition: ${from}`);
});

test('private.admin_fresh() has no age or time check', () => {
  const { body, from } = newestBody('private.admin_fresh', 'p_minutes');
  assert.equal(FORBIDDEN.test(body), false, `${RULE} Newest definition: ${from}`);
});

test('no migration leaves a session max-age helper in place', () => {
  // The newest migration that mentions the helper must be the one that drops it.
  let last = null;
  for (const f of files) {
    const sql = readFileSync(join(dir, f), 'utf8');
    if (/admin_session_max_age/i.test(sql)) last = { f, sql };
  }
  if (last) assert.match(last.sql, /drop\s+function\s+(?:if\s+exists\s+)?private\.admin_session_max_age/i, `${RULE} ${last.f} must end with the helper dropped`);
});

test('the portal has no idle logout by default', () => {
  const idle = readFileSync(join(root, 'apps', 'admin', 'src', 'lib', 'idle.ts'), 'utf8');
  assert.match(idle, /export const IDLE_LIMIT_MS\s*=\s*Number\.POSITIVE_INFINITY/, RULE);
});

test('the portal never tells staff that their sign-in expires', () => {
  const targets = ['src/lib/auth.ts', 'src/app/signin/code/CodeForm.tsx', 'src/app/signin/code/page.tsx'];
  for (const t of targets) {
    const text = readFileSync(join(root, 'apps', 'admin', t), 'utf8');
    assert.equal(/lasts\s+\d+\s+hours|renew/i.test(text), false, `${RULE} Found expiry wording in apps/admin/${t}`);
  }
});
