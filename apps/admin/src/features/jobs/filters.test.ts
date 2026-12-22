import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { RANGES } from '../dashboard/rules.ts';
import { parsePerson, parsePersonName, parsePosted, personHref, personLabel, postedHref } from './filters.ts';

const ID = '00000000-0000-4000-8000-0000000000a1';
const read = (p: string) => readFileSync(new URL(p, import.meta.url), 'utf8');

test('a person: none, an ID, or text that is not an ID', () => {
  for (const v of [undefined, null, '']) assert.deepEqual(parsePerson(v), { kind: 'none' });
  assert.deepEqual(parsePerson(ID), { kind: 'id', id: ID });
  for (const v of ['Ali Khan', '1', `${ID}x`, "' or 1=1", ['a', 'b']]) assert.deepEqual(parsePerson(v), { kind: 'invalid' }, String(v));
});

test('the chip names the person, or says the person was not found', () => {
  const person = parsePerson(ID);
  assert.equal(parsePersonName({ total: 0, rows: [], person: { id: ID, name: 'Ali Khan', role: 'resident' } }), 'Ali Khan');
  for (const v of [null, {}, { person: null }]) assert.equal(parsePersonName(v), null);
  assert.equal(personLabel(parsePerson(''), null), null, 'no chip');
  assert.equal(personLabel(person, 'Ali Khan'), 'Jobs of Ali Khan');
  assert.equal(personLabel(person, null), 'Person not found');
  assert.equal(personLabel(person, null, true), 'Jobs of one person', 'a list that did not load says nothing about the person');
  assert.equal(personLabel(parsePerson('x'), null), 'Person not found');
});

test('the dashboard card and the list use the same period, for every period', () => {
  for (const r of RANGES) {
    const url = new URL(postedHref(r.key, null), 'http://x');
    if (r.key === 'today') assert.equal(url.search, '?today=1');
    else assert.deepEqual(parsePosted(url.searchParams.get('posted')), { key: r.key, label: `Posted ${r.title}` });
  }
  const url = new URL(postedHref('today', { rpc: 'custom:2026-12-01:2026-12-05' }), 'http://x');
  assert.deepEqual(parsePosted(url.searchParams.get('posted')), { key: 'custom:2026-12-01:2026-12-05', label: 'Posted from 1 Dec 2026 to 5 Dec 2026' });
});

test('an address that is not a period is no filter', () => {
  for (const v of [undefined, '', 'all', '31d', 'custom', 'custom:2026-02-30:2026-03-01', 'custom:2026-03-02:2026-03-01', 'custom:2026-03-01:2026-03-02:x', ['7d']]) assert.equal(parsePosted(v), null, String(v));
});

test('the pages use these links: never a search by name, never all jobs behind a period', () => {
  assert.equal(personHref(ID), `/jobs?person=${ID}`);
  const user = read('../users/UserView.tsx');
  assert.match(user, /href=\{personHref\(d\.id\)\}[^>]*>See all jobs</);
  assert.doesNotMatch(user, /\/jobs\?q=/);
  assert.match(read('../../app/(portal)/dashboard/page.tsx'), /href=\{postedHref\(range, customOk\)\}/);
  assert.match(read('../dues/DuesView.tsx'), /label: 'Payments waiting', count: counts\?\.pendingWorkers/);
});

test('every link and form of the Jobs list keeps both filters, and each chip removes only its own', () => {
  const view = read('./JobsView.tsx');
  assert.match(view, /buildHref\('\/jobs', \{[^}]*person: personId, posted: posted\?\.key/);
  assert.match(view, /keep=\{\{[^}]*(\}[^}]*)*person: personId, posted: posted\?\.key/);
  assert.match(view, /name="person" value=\{personId\}/);
  assert.match(view, /name="posted" value=\{posted\.key\}/);
  assert.match(view, /base\(\{ person: null, page: null \}\)/);
  assert.match(view, /base\(\{ posted: null, page: null \}\)/);
});
