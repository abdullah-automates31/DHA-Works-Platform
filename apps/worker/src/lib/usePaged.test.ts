// The real usePaged, run with a tiny stand-in for React's hooks: a slow answer asked for by one tab must never land in another.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { test } from 'node:test';

const ts = createRequire(import.meta.url)('typescript') as typeof import('typescript');
const source = readFileSync(new URL('./usePaged.ts', import.meta.url), 'utf8');
const js = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText;

type Rows = { rows: string[]; hasMore: boolean; consumed: number };
type Hook = {
  data: { status: string; rows?: string[] };
  reload: () => Promise<void>;
  loadMore: () => Promise<void>;
  loadingMore: boolean;
};
type Slot = { value?: unknown; deps?: unknown[]; cleanup?: (() => void) | void };

function setup() {
  const slots: Slot[] = [];
  let at = 0;
  let effects: (() => void)[] = [];
  const same = (a?: unknown[], b?: unknown[]) => !!a && !!b && a.length === b.length && a.every((x, i) => Object.is(x, b[i]));
  const slot = (init: () => Slot): Slot => (slots[at++] ??= init());
  const react = {
    useState(initial: unknown) {
      const s = slot(() => ({ value: initial }));
      return [s.value, (next: unknown) => { s.value = next; }];
    },
    useRef: (initial: unknown) => slot(() => ({ value: { current: initial } })).value,
    useCallback(fn: unknown, deps: unknown[]) {
      const s = slot(() => ({}));
      if (!same(s.deps, deps)) Object.assign(s, { value: fn, deps });
      return s.value;
    },
    useEffect(fn: () => (() => void) | void, deps?: unknown[]) {
      const s = slot(() => ({}));
      if (same(s.deps, deps)) return;
      s.deps = deps;
      effects.push(() => { s.cleanup?.(); s.cleanup = fn(); });
    },
  };
  const modules: Record<string, unknown> = {
    react,
    'expo-router': { useFocusEffect: (fn: () => void) => react.useEffect(fn, [fn]) },
    './network': { useReconnectWhileFocused: () => undefined },
  };
  const exported: { usePaged?: (o: object) => Hook } = {};
  new Function('require', 'exports', js)((name: string) => modules[name], exported);

  const waiting: { tab: string; kind: string; answer: (r: Rows | null) => void }[] = [];
  const ask = (tab: string, kind: string) => new Promise<Rows | null>((answer) => { waiting.push({ tab, kind, answer }); });
  return {
    render(tab: string): Hook {
      at = 0;
      const out = exported.usePaged!({ pageSize: 20, key: tab, resetOnKey: true, first: () => ask(tab, 'first'), more: () => ask(tab, 'more') });
      const run = effects;
      effects = [];
      run.forEach((e) => e());
      return out;
    },
    async finish(tab: string, kind: string, failed = false) {
      const i = waiting.findIndex((w) => w.tab === tab && w.kind === kind);
      assert.ok(i >= 0, `no ${kind} request waiting for ${tab}`);
      const [w] = waiting.splice(i, 1);
      w!.answer(failed ? null : { rows: [`${tab}-${kind}`], hasMore: true, consumed: kind === 'more' ? 40 : 20 });
      await new Promise((r) => setTimeout(r, 0));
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
