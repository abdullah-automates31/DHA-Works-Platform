// When a list did not load, the page must not also say that it is empty ("No open cases. Nothing needs attention.") or show 0 as a number.
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../features', import.meta.url));
const files = readdirSync(root, { recursive: true, encoding: 'utf8' }).filter((f) => f.endsWith('.tsx')).map((f) => ({ f, s: readFileSync(`${root}/${f}`, 'utf8') }));

test('every list that can fail tells its empty row and its pager so', () => {
  let checked = 0;
  for (const { f, s } of files) {
    // A view that swaps the whole table for the error has nothing to tell.
    if (!s.includes('<LoadError />') || s.includes('? <LoadError /> : (') || s.includes('return <LoadError />')) continue;
    for (const tag of ['<EmptyRow ', '<PagerBar ', '<ReviewsTable ']) {
      for (const part of s.split(tag).slice(1)) {
        checked++;
        assert.ok(part.startsWith('failed={'), `${f}: ${tag.trim()} needs failed={...}`);
      }
    }
  }
  assert.ok(checked >= 16, `the lists are still found (${checked})`);
});

test('a count that did not load is null, never a parsed 0', () => {
  for (const { f, s } of files.filter((x) => /(Reports|Helpline|Dues|Requests)View[.]tsx$/.test(x.f))) {
    assert.ok(!/parse(Counts|Summary)[(]\w+[.]error [?] null/.test(s), `${f}: a failed count is read as 0`);
  }
  for (const area of ['reports', 'jobs', 'users', 'verification']) {
    const s = readFileSync(`${root}/${area}/queries.ts`, 'utf8');
    assert.match(s, /return error [?] null : parse\w*Counts[(]data[)]/, area);
  }
});

test('the dashboard shows no figure and no "nothing needs attention" when it did not load', () => {
  const s = readFileSync(fileURLToPath(new URL('../app/(portal)/dashboard/page.tsx', import.meta.url)), 'utf8');
  assert.equal(s.split('{error ? null : (').length - 1, 2);
  assert.ok(s.indexOf('{error ? null : (') < s.indexOf('className="grid4"'));
});
