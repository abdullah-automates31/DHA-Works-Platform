import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';

import { createScreen, loadSource } from '../testing/hooks.ts';

type Lock = { busy: boolean; run: <T>(action: () => Promise<T>) => Promise<T | undefined> };

function setup() {
  const screen = createScreen();
  const { useActionLock } = loadSource(new URL('./useActionLock.ts', import.meta.url), { react: screen.react }) as { useActionLock: () => Lock };
  return () => screen.render(useActionLock);
}

test('two taps in the same moment run the action once', async () => {
  const render = setup();
  const lock = render(); // both taps come from the same render, so "busy" is still false for the second
  let runs = 0;
  let finish: (v: string) => void = () => undefined;
  const action = () => { runs++; return new Promise<string>((r) => { finish = r; }); };
  const first = lock.run(action);
  const second = lock.run(action);
  assert.equal(await second, undefined);
  assert.equal(runs, 1);
  assert.equal(render().busy, true);
  finish('done');
  assert.equal(await first, 'done');
  assert.equal(render().busy, false);
  await Promise.all([lock.run(async () => runs++)]);
  assert.equal(runs, 2, 'unlocked after a success');
});

test('unlocks when the action rejects or throws, and the caller gets the error', async () => {
  const render = setup();
  const lock = render();
  await assert.rejects(lock.run(async () => Promise.reject(new Error('refused'))), /refused/);
  await assert.rejects(lock.run(() => { throw new Error('threw'); }), /threw/);
  assert.equal(render().busy, false);
  assert.equal(await lock.run(async () => 'again'), 'again');
});

test('every screen that changes a job or sends money uses the lock', () => {
  const read = (p: string) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
  for (const file of ['status', 'quote', 'cash', 'cancel', 'report'].map((n) => `app/(app)/job/[id]/${n}.tsx`).concat('components/DuesPayForm.tsx', 'components/TimeRequestCard.tsx')) {
    const text = read(file);
    assert.ok(text.includes('useActionLock()'), `${file} uses the lock`);
    assert.ok(!/set(Busy|Sending|EtaSending)\(/.test(text), `${file} has no second busy flag of its own`);
  }
});
