// Test helper only (never imported by the app): runs a real hook file with a tiny stand-in for React, so that timing rules
// (late answers, double taps) can be tested with plain `node --test`.
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const ts = createRequire(import.meta.url)('typescript') as typeof import('typescript');
type Slot = { value?: unknown; deps?: unknown[]; cleanup?: (() => void) | void };

export const tick = () => new Promise<void>((r) => setTimeout(r, 0));

/** Loads a source file with `modules` standing in for its imports. */
export function loadSource(file: URL, modules: Record<string, unknown>): Record<string, unknown> {
  const js = ts.transpileModule(readFileSync(file, 'utf8'), { fileName: file.pathname, compilerOptions: { jsx: ts.JsxEmit.ReactJSX, module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true } }).outputText;
  const exported: Record<string, unknown> = {};
  new Function('require', 'exports', js)((name: string) => {
    if (!(name in modules)) throw new Error(`no stand-in for ${name}`);
    return modules[name];
  }, exported);
  return exported;
}

/** A screen: `render(hook)` runs the hook once, with state, refs and effects kept between renders; `unmount` runs the clean-ups. */
export function createScreen() {
  const slots: Slot[] = [];
  let at = 0;
  let effects: (() => void)[] = [];
  const same = (a?: unknown[], b?: unknown[]) => !!a && !!b && a.length === b.length && a.every((x, i) => Object.is(x, b[i]));
  const slot = (init: () => Slot): Slot => (slots[at++] ??= init());
  const react = {
    useState(initial: unknown) {
      const s = slot(() => ({ value: typeof initial === 'function' ? (initial as () => unknown)() : initial }));
      return [s.value, (next: unknown) => { s.value = typeof next === 'function' ? (next as (v: unknown) => unknown)(s.value) : next; }];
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
  return {
    react,
    router: { useFocusEffect: (fn: () => void) => react.useEffect(fn, [fn]) },
    render<T>(hook: () => T): T {
      at = 0;
      const out = hook();
      const run = effects;
      effects = [];
      run.forEach((e) => e());
      return out;
    },
    unmount() {
      slots.forEach((s) => s.cleanup?.());
    },
  };
}
