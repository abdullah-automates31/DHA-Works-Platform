import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readdirSync, readFileSync } from 'node:fs';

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

test('every screen that sends something uses the lock, and none keeps a busy flag of its own', () => {
  const src = new URL('../', import.meta.url);
  const files = readdirSync(src, { recursive: true, encoding: 'utf8' }).map((f) => f.replaceAll('\\', '/')).filter((f) => f.endsWith('.tsx'));
  assert.ok(files.length > 40, 'the screens were found');
  const own = /const \[\w*(busy|sending|saving|submitting|verifying|loading|reloading|withdrawing|uploading)\w*, \w+\] = useState/i;
  for (const file of files) assert.ok(!own.test(readFileSync(new URL(file, src), 'utf8')), `${file} has its own busy flag: use useActionLock`);
  for (const file of [
    ...['status', 'quote', 'cash', 'cancel', 'report'].map((n) => `app/(app)/job/[id]/${n}.tsx`),
    ...['about', 'areas', 'documents', 'references', 'introduction', 'work'].map((n) => `app/(app)/${n}.tsx`),
    ...['change-phone', 'close-account', 'notifications', 'personal', 'professional', 'support', 'verification'].map((n) => `app/(app)/settings/${n}.tsx`),
    'app/(auth)/sign-in.tsx', 'app/(auth)/verify.tsx',
    'components/CrashBoundary.tsx', 'components/DocumentUpdates.tsx', 'components/DuesPayForm.tsx', 'components/TimeRequestCard.tsx',
  ]) assert.ok(readFileSync(new URL(file, src), 'utf8').includes('useActionLock()'), `${file} uses the lock`);
});
