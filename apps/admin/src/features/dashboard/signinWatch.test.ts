import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { test } from 'node:test';
import { EMPTY_WATCH, parseSigninWatch, watchHeadline, watchHelp, watchLevel, watchSummary } from './signinWatch.ts';

const w = (over: Partial<typeof EMPTY_WATCH> = {}) => ({ ...EMPTY_WATCH, ...over });

test('a reply that does not look right becomes quiet zeros', () => {
  for (const bad of [null, undefined, 'x', 7, [], { wrong_1h: -3 }, { wrong_1h: 'many' }, { recent: 'no' }]) {
    const p = parseSigninWatch(bad);
    assert.equal(p.wrong1h, 0);
    assert.deepEqual(p.recent, []);
    assert.equal(watchLevel(p), 'quiet');
  }
});

test('the reply is read into counts and a clean event list', () => {
  const p = parseSigninWatch({
    wrong_1h: 3, locked_1h: 1, issued_1h: 2, wrong_24h: 5, locked_24h: 1, issued_24h: 4, accounts_hit_24h: 2,
    recent: [
      { at: '2026-12-19T10:00:00Z', kind: 'admin_code_locked', who: 'Staff Two' },
      { at: 'not a date', kind: 'admin_code_wrong', who: 'Skipped' },
      { at: '2026-12-19T09:00:00Z', kind: 'something_else', who: 'Skipped too' },
      { at: '2026-12-19T08:00:00Z', kind: 'admin_code_wrong', who: '  Staff\nOne  ' },
      { at: '2026-12-19T07:00:00Z', kind: 'admin_code_wrong' },
    ],
  });
  assert.equal(p.wrong1h, 3);
  assert.equal(p.accountsHit24h, 2);
  assert.deepEqual(p.recent.map((e) => e.who), ['Staff Two', 'Staff One', 'Unknown staff member']);
  assert.equal(p.recent.length, 3, 'unknown kinds and bad dates are dropped');
  assert.ok(parseSigninWatch({ recent: Array.from({ length: 40 }, () => ({ at: '2026-12-19T10:00:00Z', kind: 'admin_code_wrong', who: 'A' })) }).recent.length <= 10);
});

test('the level: quiet, notice, alert', () => {
  assert.equal(watchLevel(w()), 'quiet');
  assert.equal(watchLevel(w({ wrong24h: 9, locked24h: 2, issued24h: 9 })), 'quiet', 'only the last hour decides the level');
  assert.equal(watchLevel(w({ wrong1h: 1 })), 'notice');
  assert.equal(watchLevel(w({ wrong1h: 4 })), 'notice');
  assert.equal(watchLevel(w({ wrong1h: 5 })), 'alert');
  assert.equal(watchLevel(w({ locked1h: 1 })), 'alert', 'a lock is always an alert');
  assert.equal(watchLevel(w({ issued1h: 3 })), 'quiet');
  assert.equal(watchLevel(w({ issued1h: 4 })), 'alert', 'four code requests in an hour: the limit is five');
});

test('the words are plain and the singular is right', () => {
  assert.equal(watchHeadline(w()), 'No wrong sign-in codes in the last hour.');
  assert.equal(watchHeadline(w({ wrong1h: 1 })), '1 wrong sign-in code in the last hour.');
  assert.equal(watchHeadline(w({ wrong1h: 3, locked1h: 1 })), '3 wrong sign-in codes and 1 account lock in the last hour.');
  assert.equal(watchHelp(w()), null);
  assert.match(watchHelp(w({ wrong1h: 2 })) ?? '', /mistyped/);
  assert.match(watchHelp(w({ locked1h: 1 })) ?? '', /cannot let anyone in/);
  assert.equal(watchSummary(w({ wrong24h: 1, locked24h: 0, issued24h: 1, accountsHit24h: 1 })), 'Last 24 hours: 1 wrong code, 0 locks, 1 code sent, 1 staff account affected.');
});

test('the dashboard asks for it separately, so a failure cannot break the page, and the database function is staff-only and read-only', () => {
  const page = readFileSync(new URL('../../app/(portal)/dashboard/page.tsx', import.meta.url), 'utf8');
  assert.match(page, /supabase\.rpc\('admin_signin_code_watch'\)/);
  assert.match(page, /watchRes\.error \? EMPTY_WATCH/);
  assert.match(page, /watchRes\.error \? 'Not loaded'/, 'a failed read is not shown as "Quiet"');
  // The migration files exist only in the monorepo; the standalone portal copy has no supabase folder.
  const sqlUrl = new URL('../../../../../supabase/migrations/20261219110000_admin_signin_code_watch.sql', import.meta.url);
  if (existsSync(sqlUrl)) {
    const sql = readFileSync(sqlUrl, 'utf8');
    assert.match(sql, /if not public\.is_admin\(\) then/);
    assert.match(sql, /revoke all on function public\.admin_signin_code_watch\(\) from public, anon/);
    assert.ok(!/\b(insert|update|delete)\b\s+(into|from)?\s*public\./i.test(sql.replace(/--.*$/gm, '')), 'it only reads');
    assert.ok(!/email|phone|ip_address|session_id|code_hash/i.test(sql.replace(/--.*$/gm, '')), 'no sensitive column is read');
  }
});

test('the audit names it reads are the ones the sign-in code functions write', { skip: !existsSync(new URL('../../../../../supabase/migrations/20261115110000_admin_email_code_second_factor.sql', import.meta.url)) && 'migration files exist only in the monorepo' }, () => {
  const second = readFileSync(new URL('../../../../../supabase/migrations/20261115110000_admin_email_code_second_factor.sql', import.meta.url), 'utf8');
  const issue = readFileSync(new URL('../../../../../supabase/migrations/20261119140000_admin_password_reset.sql', import.meta.url), 'utf8');
  const first = readFileSync(new URL('../../../../../supabase/migrations/20261107000037_admin_second_factor.sql', import.meta.url), 'utf8');
  assert.match(second, /'admin_code_wrong'/);
  assert.match(second, /'admin_code_locked'/);
  assert.ok(/'admin_code_issued'/.test(first) || /'admin_code_issued'/.test(issue));
});
