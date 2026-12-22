import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

// Phone-width rules (owner, 17 Dec): every portal page was measured at 390 px; nothing scrolls the whole page sideways and a wide table
// scrolls inside its own card. These guards keep the two causes found that day from coming back.
const src = fileURLToPath(new URL('..', import.meta.url));
const portalCss = readFileSync(join(src, 'app/portal.css'), 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');

function files(dir: string, out: string[] = []): string[] {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) files(p, out);
    else if (p.endsWith('.tsx')) out.push(p);
  }
  return out;
}

const phoneBlock = portalCss.match(/@media \(max-width:700px\)\{([\s\S]*)\}\s*$/)?.[1] ?? '';

test('portal.css has a phone block, and it is the last block (so it wins over the 1000 px rules)', () => {
  assert.ok(phoneBlock.length > 200, 'a @media (max-width:700px) block closes the file');
});

test('phone: the menu is one scrolling strip, not a wrapping block', () => {
  assert.match(phoneBlock, /\.nav\{[^}]*flex-wrap:nowrap[^}]*overflow-x:auto/);
});

test('phone: the three grids that pages set inline are forced with !important (an inline style beats a normal rule)', () => {
  assert.match(phoneBlock, /\.split\{grid-template-columns:minmax\(0,1fr\) !important\}/);
  assert.match(phoneBlock, /\.grid4\{[^}]*!important\}/);
  assert.match(phoneBlock, /\.kv\{[^}]*!important/);
});

test('every table sits in a .tw card, which scrolls sideways on its own (a bare table pushed the whole page wide)', () => {
  const bare: string[] = [];
  for (const f of files(src)) {
    const text = readFileSync(f, 'utf8');
    for (const m of text.matchAll(/<table\b/g)) {
      const before = text.slice(Math.max(0, m.index! - 500), m.index!);
      if (!/className=(?:"|\{`)tw[ "`]/.test(before)) bare.push(`${f.slice(src.length)}:${text.slice(0, m.index!).split('\n').length}`);
    }
  }
  assert.deepEqual(bare, [], 'wrap these tables in <div className="tw">');
});

// E2E check 19 Dec: on a long page the menu (and Sign out) scrolled out of view, and the documents on a person's page loaded at full size at once.
test('wide screens: the menu is sticky and full height, and the narrow layouts do not get it', () => {
  const wide = portalCss.match(/@media \(min-width:1001px\)\{([\s\S]*?)\n\}/)?.[1] ?? '';
  assert.match(wide, /\.nav\{[^}]*position:sticky[^}]*top:0[^}]*height:100vh[^}]*overflow:hidden/);
  assert.doesNotMatch(portalCss.replace(/@media \(min-width:1001px\)\{[\s\S]*?\n\}/, ''), /\.nav\{[^}]*position:sticky/);
});

test('every picture made from a signed document or screenshot link loads lazily', () => {
  const missing: string[] = [];
  for (const f of files(src)) {
    const text = readFileSync(f, 'utf8');
    for (const m of text.matchAll(/<img\b[^>]*src=\{url\}[^>]*>/g)) {
      if (!/loading="lazy"/.test(m[0])) missing.push(`${f.slice(src.length)}:${text.slice(0, m.index!).split('\n').length}`);
    }
  }
  assert.deepEqual(missing, [], 'add loading="lazy" to these pictures');
});

test('the side menu is a labelled navigation landmark, and its links do not prefetch', () => {
  const sidebar = readFileSync(join(src, 'components/Sidebar.tsx'), 'utf8');
  assert.match(sidebar, /<nav aria-label="Main menu" className="navlist"/);
  assert.match(sidebar, /<Link key=\{it\.href\}[^>]*prefetch=\{false\}/);
});

test('tabs and filter pills say which one is current to a screen reader', () => {
  const bits = readFileSync(join(src, 'components/ListBits.tsx'), 'utf8');
  assert.equal((bits.match(/aria-current=/g) ?? []).length, 2);
  assert.match(readFileSync(join(src, 'features/verification/QueueView.tsx'), 'utf8'), /className=\{`tab[^`]*`\}[^>]*aria-current/);
});

// 22 Dec: the pinned Sign out bar lay over the last link (Settings) in a short window.
test('wide screens: only the links scroll; the logo and Sign out are outside that part, so they never cover a link', () => {
  assert.match(portalCss, /\.navlist\{[^}]*flex:1 1 auto[^}]*min-height:0[^}]*overflow-y:auto/);
  assert.doesNotMatch(portalCss, /\.nav \.me\{[^}]*position:sticky/);
  const sidebar = readFileSync(join(src, 'components/Sidebar.tsx'), 'utf8');
  assert.ok(sidebar.indexOf('</nav>') < sidebar.indexOf('className="me"'), 'Sign out comes after the list, not inside it');
});

test('every filter pill that shows an active state also says it to a screen reader', () => {
  const queue = readFileSync(join(src, 'features/verification/QueueView.tsx'), 'utf8');
  assert.equal((queue.match(/className=\{`pill[^`]*`\}[^>]*aria-current/g) ?? []).length, 2);
  assert.match(readFileSync(join(src, 'features/helpline/HelplineView.tsx'), 'utf8'), /className=\{`pill[^`]*`\}[^>]*aria-current/);
});

// 22 Dec: a click on a tab changed nothing on screen until the server answered (0.3 to 0.5 seconds), so the portal felt stuck.
test('every menu, tab, filter and page link reacts to the click at once', () => {
  const count = (f: string) => (readFileSync(join(src, f), 'utf8').match(/<LinkPending \/>/g) ?? []).length;
  assert.equal(count('components/Sidebar.tsx'), 1);
  assert.equal(count('features/settings/SettingsNav.tsx'), 1);
  assert.equal(count('components/ListBits.tsx'), 4, 'tab, pill, Previous, Next');
  assert.match(portalCss, /\.sset:has\(\.snav \.lp\) \.sbody\{display:none\}/);
  assert.match(portalCss, /\.navlist \.ni:has\(\.lp\)/);
});
