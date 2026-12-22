// The loader behind the job, job status, dues and payment screens.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';

import { createScreen, loadSource, tick } from '../testing/hooks.ts';
import * as newest from './newest.ts';

type State = { status: string; name?: string };
type Hook = { state: State; reload: (showLoading?: boolean) => Promise<void> };

function setup() {
  const screen = createScreen();
  const { useKeyedLoad } = loadSource(new URL('./useKeyedLoad.ts', import.meta.url), { react: screen.react, 'expo-router': screen.router, './newest': newest }) as {
    useKeyedLoad: (key: string, fetch: (key: string) => Promise<State>) => Hook;
  };
  const waiting: { key: string; answer: (s: State) => void; fail: (e: Error) => void }[] = [];
  const fetch = (key: string) => new Promise<State>((answer, fail) => { waiting.push({ key, answer, fail }); });
  return {
    waiting,
    unmount: screen.unmount,
    render: (key: string) => screen.render(() => useKeyedLoad(key, fetch)),
    async answer(index: number, name: string | null) {
      const [w] = waiting.splice(index, 1);
      if (name === null) w!.fail(new TypeError('Network request failed'));
      else w!.answer({ status: 'ready', name });
      await tick();
    },
  };
}

test('an older, slower answer never replaces a newer one', async () => {
  const h = setup();
  void h.render('A').reload();
  await h.answer(1, 'cash recorded');
  await h.answer(0, 'in progress');
  assert.equal(h.render('A').state.name, 'cash recorded');
});

test("job A's data is never shown under job B, not even when B fails to load", async () => {
  const h = setup();
  h.render('A');
  await h.answer(0, 'job A');
  assert.equal(h.render('A').state.name, 'job A');
  void h.render('A').reload(); // slow, still on its way when the screen turns to B
  assert.deepEqual(h.render('B').state, { status: 'loading' }, 'at once, before B has answered');
  await h.answer(0, 'job A, late');
  assert.deepEqual(h.render('B').state, { status: 'loading' });
  await h.answer(0, null);
  assert.deepEqual(h.render('B').state, { status: 'error' }, 'A is not kept as "the last good answer"');
});

test('a failed or throwing reload keeps what is on screen; a failed first load is an error with a way back', async () => {
  const h = setup();
  h.render('A');
  await h.answer(0, null);
  assert.equal(h.render('A').state.status, 'error');
  void h.render('A').reload(true);
  assert.equal(h.render('A').state.status, 'loading', 'Try again shows that it is loading');
  await h.answer(0, 'job A');
  void h.render('A').reload();
  await h.answer(0, null);
  assert.equal(h.render('A').state.name, 'job A');
});

test('an answer for a screen that was left is dropped', async () => {
  const h = setup();
  h.render('A');
  h.unmount();
  await h.answer(0, 'late');
  assert.equal(h.render('A').state.status, 'loading');
});

test('the job, status, dues and profile loaders are ordered', () => {
  const read = (p: string) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
  for (const f of ['features/job/useJob.ts', 'features/myjobs/useJobStatus.ts', 'features/dues/useMyDues.ts', 'features/dues/useDueDetail.ts', 'features/dues/usePaymentDetail.ts']) assert.ok(read(f).includes('useKeyedLoad('), f);
  assert.ok(read('lib/profile.tsx').includes('newest.lands('), 'lib/profile.tsx');
});
