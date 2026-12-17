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
