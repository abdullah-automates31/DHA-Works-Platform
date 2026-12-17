import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const css = readFileSync(new URL('../app/admin.css', import.meta.url), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');

// A visited link must not turn a button's text into the same colour as its background. `:visited` counts as a
// pseudo-class in specificity, so `a:visited{color:navy}` outside :where() beat `.btn{color:#fff}` and every visited
// "Review" button showed navy text on a navy button (17 Dec). Inside :where() the whole selector has zero specificity.
test('every :visited rule sits inside :where() so it never beats a class', () => {
  const selectors = css.split('}').map((r) => r.split('{')[0]!).filter((sel) => sel.includes(':visited'));
  assert.ok(selectors.length >= 1, 'the visited-link rule exists');
  for (const sel of selectors) {
    const outside = sel.replace(/:where\([^)]*\)/g, '');
    assert.ok(!outside.includes(':visited'), `${sel.trim()}: :visited must be inside :where()`);
  }
});

test('the guard can fail: a bare a:visited rule is caught', () => {
  const bad = 'a:visited{color:red}';
  assert.ok(bad.replace(/:where\([^)]*\)/g, '').includes(':visited'));
});

test('buttons keep their own text colour', () => {
  assert.match(css, /\.btn\{[^}]*background:var\(--g\);color:#fff/, '.btn is white on navy');
});
