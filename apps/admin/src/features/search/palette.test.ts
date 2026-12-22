import assert from 'node:assert/strict';
import { test } from 'node:test';
import { flatten, hrefFor, isShortcut, localPhone, moveActive, newestSearch, NO_RESULTS, parseQuick, quickQuery } from './palette.ts';

/** A search whose answers arrive when the test says so. */
function slowSearch() {
  const calls: { q: string; answer: (v: string) => void; fail: () => void }[] = [];
  const search = newestSearch((q: string) => new Promise<string>((answer, reject) => calls.push({ q, answer, fail: () => reject(new Error('network')) })));
  return { calls, search };
}

test('Enter, then the 250 ms timer for the same text: one search, and Enter still gets its answer', async () => {
  const { calls, search } = slowSearch();
  const enter = search.run('DW-2870');
  const timer = search.run('DW-2870');
  assert.equal(calls.length, 1);
  calls[0]?.answer('job');
  assert.equal(await enter, 'job');
  assert.equal(await timer, 'job');
  void search.run('DW-2870');
  assert.equal(calls.length, 2, 'a finished search is asked again');
});

test('newer text, closing the palette and a late failure: the old answer is dropped', async () => {
  const { calls, search } = slowSearch();
  const old = search.run('DW-28');
  const newer = search.run('DW-2870');
  calls[1]?.answer('new');
  calls[0]?.answer('old');
  assert.equal(await old, null);
  assert.equal(await newer, 'new');
  const lateFailure = search.run('a1');
  const closed = search.run('a2');
  search.cancel();
  calls[2]?.fail();
  calls[3]?.answer('x');
  assert.equal(await lateFailure, null);
  assert.equal(await closed, null);
  const failing = search.run('a3');
  calls[4]?.fail();
  await assert.rejects(failing, /network/);
});

const sample = {
  jobs: [{ id: 'j1', code: 'DW-2870', title: 'Kitchen sink', status: 'scheduled', phase: 6, exact: true, updated_at: 'x' }],
  workers: [{ id: 'w1', code: 'W-2001', name: 'Usman', phone: '+923323524004', verification: 'approved', account: 'active', cnic: 'NEVER' }],
  residents: [{ id: 'r1', name: 'Rida', phone: null, verification: 'pending', account: 'active' }],
};

test('results are read per group, and nothing beyond the known fields is kept', () => {
  const r = parseQuick(sample);
  assert.equal(r.jobs[0]?.code, 'DW-2870');
  assert.equal(r.workers[0]?.name, 'Usman');
  assert.equal(r.workers[0]?.code, 'W-2001');
  assert.equal(r.residents[0]?.code, null);
  assert.equal(r.residents[0]?.phone, null);
  assert.equal('cnic' in (r.workers[0] ?? {}), false);
});

test('a broken reply shows no results instead of breaking the palette', () => {
  assert.deepEqual(parseQuick(null), NO_RESULTS);
  assert.deepEqual(parseQuick({ jobs: 'x', workers: [null, 3] }), NO_RESULTS);
  assert.equal(parseQuick({ jobs: Array.from({ length: 9 }, (_, i) => ({ id: `j${i}`, code: `DW-${i}` })) }).jobs.length, 5);
});

test('arrow keys walk jobs, workers, residents and wrap around', () => {
  const items = flatten(parseQuick(sample));
  assert.deepEqual(items.map((i) => i.id), ['j1', 'w1', 'r1']);
  assert.equal(moveActive(-1, 3, 1), 0);
  assert.equal(moveActive(-1, 3, -1), 2);
  assert.equal(moveActive(2, 3, 1), 0);
  assert.equal(moveActive(0, 3, -1), 2);
  assert.equal(moveActive(0, 0, 1), -1);
});

test('a job opens the job page, a person opens the user page', () => {
  const [job, worker] = flatten(parseQuick(sample));
  assert.ok(job && worker);
  assert.equal(hrefFor(job), '/jobs/j1');
  assert.equal(hrefFor(worker), '/users/w1');
});

test('a person who is not approved opens the review page, not a user page that does not exist', () => {
  const [, worker, resident] = flatten(parseQuick(sample));
  assert.ok(worker?.kind === 'worker' && resident);
  assert.equal(hrefFor(resident), '/residents/r1'); // pending
  for (const verification of ['pending', 'visit_hq', 'needs_changes', 'rejected']) assert.equal(hrefFor({ ...worker, verification }), '/workers/w1');
  assert.equal(hrefFor({ ...worker, verification: 'incomplete' }), '/search?q=W-2001'); // nothing sent yet: no review page either
});

test('Ctrl+K and Cmd+K open the palette; other keys do not', () => {
  const k = { key: 'k', ctrlKey: false, metaKey: false, altKey: false, shiftKey: false };
  assert.equal(isShortcut({ ...k, ctrlKey: true }), true);
  assert.equal(isShortcut({ ...k, metaKey: true }), true);
  assert.equal(isShortcut({ ...k, key: 'K', ctrlKey: true }), true);
  assert.equal(isShortcut(k), false);
  assert.equal(isShortcut({ ...k, ctrlKey: true, shiftKey: true }), false);
  assert.equal(isShortcut({ ...k, key: 'j', ctrlKey: true }), false);
});

test('the query is cleaned and cut at 60 characters; phones show in the local form', () => {
  assert.equal(quickQuery('  DW-2870 \u0000 '), 'DW-2870');
  assert.equal(quickQuery('x'.repeat(100)).length, 60);
  assert.equal(localPhone('+923323524004'), '0332 3524004');
  assert.equal(localPhone(null), null);
});
