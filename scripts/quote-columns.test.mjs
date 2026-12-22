// public.quotes has column-level grants: a column the worker app selects but nobody granted breaks the whole screen (0087).
// pgTAP (privilege_guard.test.sql) proves the grants for a list of columns; this keeps that list equal to what the app really selects.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const walk = (dir) => readdirSync(dir).flatMap((n) => {
  const p = join(dir, n);
  return statSync(p).isDirectory() ? walk(p) : /\.tsx?$/.test(n) && !/\.test\./.test(n) ? [p] : [];
});

/** Columns of every from('quotes') query: the select list (a literal or a constant) and the columns it filters or sorts by. */
export function quoteColumns(source, constants) {
  const out = new Set();
  for (const part of source.split(/from\(\s*['"]quotes['"]\s*\)/).slice(1)) {
    const query = part.split(';')[0];
    const select = query.match(/\.select\(\s*(?:['"`]([^'"`]+)['"`]|([A-Z_]+))/);
    if (!select) throw new Error(`a quotes query whose columns cannot be read: ${query.slice(0, 80)}`);
    const list = select[1] ?? constants[select[2]];
    if (!list) throw new Error(`unknown column list ${select[2]}`);
    if (list.includes('*')) throw new Error('select * on quotes');
    list.split(',').forEach((c) => out.add(c.trim()));
    for (const m of query.matchAll(/\.(?:eq|neq|in|is|gt|gte|lt|lte|order|not)\(\s*['"]([a-z_]+)['"]/g)) out.add(m[1]);
  }
  return out;
}

test('every quotes column the worker app reads is on the list pgTAP checks', () => {
  const sources = walk(join(root, 'apps', 'worker', 'src')).map((f) => readFileSync(f, 'utf8'));
  const constants = Object.fromEntries(sources.flatMap((s) => [...s.matchAll(/const ([A-Z_]+) = ['"]([^'"]+)['"]/g)].map((m) => [m[1], m[2]])));
  const used = new Set(sources.flatMap((s) => [...quoteColumns(s, constants)]));
  assert.ok(used.size >= 10, 'the worker app still reads quotes (or this test no longer finds the queries)');
  const sql = readFileSync(join(root, 'supabase', 'tests', 'privilege_guard.test.sql'), 'utf8');
  const listed = new Set([...sql.match(/insert into app_reads values([\s\S]*?);/)[1].matchAll(/'([a-z_]+)'/g)].map((m) => m[1]));
  assert.deepEqual([...used].filter((c) => !listed.has(c)), []);
});

test('the reader sees literals, constants and filters, and refuses what it cannot read', () => {
  assert.deepEqual([...quoteColumns("from('quotes').select('id, total').eq('job_id', x);", {})], ['id', 'total', 'job_id']);
  assert.deepEqual([...quoteColumns("from('quotes').select(COLS);", { COLS: 'a, b' })], ['a', 'b']);
  assert.throws(() => quoteColumns("from('quotes').select(cols);", {}));
  assert.throws(() => quoteColumns("from('quotes').select('*');", {}));
});
