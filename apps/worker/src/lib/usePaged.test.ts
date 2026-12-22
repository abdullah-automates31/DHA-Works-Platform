// The real usePaged, run with a tiny stand-in for React's hooks: a slow answer asked for by one tab must never land in another.
import assert from 'node:assert/strict';
import { test } from 'node:test';

import { createScreen, loadSource, tick } from '../testing/hooks.ts';
import * as newest from './newest.ts';

type Rows = { rows: string[]; hasMore: boolean; consumed: number };
type Hook = {
  data: { status: string; rows?: string[] };
  reload: () => Promise<void>;
  loadMore: () => Promise<void>;
  loadingMore: boolean;
};

function setup() {
  const screen = createScreen();
  const { usePaged } = loadSource(new URL('./usePaged.ts', import.meta.url), {
    react: screen.react,
    'expo-router': screen.router,
    './network': { useReconnectWhileFocused: () => undefined },
    './newest': newest,
  }) as { usePaged: (o: object) => Hook };

  const waiting: { tab: string; kind: string; answer: (r: Rows | null) => void; fail: (e: Error) => void }[] = [];
  const ask = (tab: string, kind: string) => new Promise<Rows | null>((answer, fail) => { waiting.push({ tab, kind, answer, fail }); });
  return {
    render(tab: string): Hook {
      return screen.render(() => usePaged({ pageSize: 20, key: tab, resetOnKey: true, first: () => ask(tab, 'first'), more: () => ask(tab, 'more') }));
    },
    async finish(tab: string, kind: string, failed = false) {
      const i = waiting.findIndex((w) => w.tab === tab && w.kind === kind);
      assert.ok(i >= 0, `no ${kind} request waiting for ${tab}`);
      const [w] = waiting.splice(i, 1);
      w!.answer(failed ? null : { rows: [`${tab}-${kind}`], hasMore: true, consumed: kind === 'more' ? 40 : 20 });
      await tick();
    },
    /** Answers the request at this place in the queue (0 = asked first). */
    async finishAt(index: number, outcome: string | null | Error) {
      const [w] = waiting.splice(index, 1);
      if (outcome instanceof Error) w!.fail(outcome);
      else w!.answer(outcome === null ? null : { rows: [outcome], hasMore: true, consumed: 20 });
      await tick();
    },
  };
}

for (const [action, kind] of [['reload', 'first'], ['loadMore', 'more']] as const) {
  test(`a late ${action} of the old tab never replaces the rows of the new tab`, async () => {
    const h = setup();
    h.render('active');
    await h.finish('active', 'first');
    void h.render('active')[action]();
    h.render('completed');
    await h.finish('completed', 'first');
    assert.deepEqual(h.render('completed').data.rows, ['completed-first']);
    await h.finish('active', kind);
    assert.deepEqual(h.render('completed').data.rows, ['completed-first']);
  });
}

test('Show more on the new tab works while the old tab is still loading more, and keeps its own lock', async () => {
  const h = setup();
  h.render('active');
  await h.finish('active', 'first');
  void h.render('active').loadMore();
  h.render('completed');
  await h.finish('completed', 'first');
  void h.render('completed').loadMore();
  await h.finish('active', 'more');
  assert.equal(h.render('completed').loadingMore, true, 'the old answer does not release the new lock');
  await h.finish('completed', 'more');
  const done = h.render('completed');
  assert.deepEqual(done.data.rows, ['completed-more']);
  assert.equal(done.loadingMore, false);
});

test('reload and Show more still work on the same tab', async () => {
  const h = setup();
  h.render('active');
  await h.finish('active', 'first');
  void h.render('active').loadMore();
  await h.finish('active', 'more');
  assert.deepEqual(h.render('active').data.rows, ['active-more']);
  void h.render('active').reload();
  await h.finish('active', 'first', true);
  assert.deepEqual(h.render('active').data.rows, ['active-more'], 'a failed reload keeps the list');
});

test('a slow old answer never replaces a newer one, whoever asked for it', async () => {
  const h = setup();
  const first = h.render('active'); // asked by the screen coming to the front
  void first.reload(); // asked by a notice a moment later
  await h.finishAt(1, 'new');
  assert.deepEqual(h.render('active').data.rows, ['new']);
  await h.finishAt(0, 'old');
  assert.deepEqual(h.render('active').data.rows, ['new'], 'the focus load is ordered too');

  void h.render('active').reload();
  void h.render('active').reload();
  await h.finishAt(1, 'newest');
  await h.finishAt(0, 'late');
  assert.deepEqual(h.render('active').data.rows, ['newest']);
});

test('going to another tab and back: the first visit cannot overwrite the second', async () => {
  const h = setup();
  h.render('active');
  await h.finish('active', 'first');
  void h.render('active').reload(); // slow
  h.render('completed');
  h.render('active');
  await h.finishAt(2, 'second visit');
  await h.finishAt(0, 'first visit');
  assert.deepEqual(h.render('active').data.rows, ['second visit']);
});

test('when the newer request fails, the older one that succeeds is still shown', async () => {
  const h = setup();
  void h.render('active').reload();
  await h.finishAt(1, null);
  assert.equal(h.render('active').data.status, 'error');
  await h.finishAt(0, 'arrived');
  assert.deepEqual(h.render('active').data.rows, ['arrived']);
});

test('a request that throws is a failed load, not an unhandled rejection', async () => {
  const h = setup();
  h.render('active');
  await h.finishAt(0, new TypeError('Network request failed'));
  assert.equal(h.render('active').data.status, 'error');
  const again = h.render('active').reload();
  await h.finishAt(0, 'back');
  await again;
  assert.deepEqual(h.render('active').data.rows, ['back']);
});
