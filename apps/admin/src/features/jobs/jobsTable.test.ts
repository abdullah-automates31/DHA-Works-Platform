import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

// Jobs table (owner, 16 Dec): no sideways scroll at 1150 px, 1366 and 1920, job codes on one line, a sticky header, and the
// whole row opens the job while the code stays a real link. Measured in Chrome at the three widths; these lines keep it so.
const view = readFileSync(new URL('./JobsView.tsx', import.meta.url), 'utf8');
const css = readFileSync(new URL('../../app/admin.css', import.meta.url), 'utf8');
const row = readFileSync(new URL('../../components/ClickRow.tsx', import.meta.url), 'utf8');

test('the jobs table has no fixed minimum width and its box does not scroll sideways on a desktop', () => {
  assert.match(view, /className="tw jobs"/);
  assert.match(view, /className="tbl jobs"/);
  assert.match(css, /\.tbl\.jobs\{min-width:0/);
  assert.match(css, /\.tw\.jobs\{overflow:visible\}/);
  assert.match(css, /@media \(max-width:1280px\)\{[^\n]*\.tbl\.jobs \.chip\{white-space:normal/);
});

test('the header sticks and the job code never wraps', () => {
  assert.match(css, /\.tbl\.jobs thead th\{position:sticky;top:0/);
  assert.match(css, /\.tbl\.jobs \.nw\{white-space:nowrap\}/);
  assert.match(view, /<td className="nw"><Link href=\{`\/jobs\/\$\{j\.id\}`\}/);
});

test('every row is a ClickRow to the job page, and the code is still a real link', () => {
  assert.match(view, /<ClickRow key=\{j\.id\} href=\{`\/jobs\/\$\{j\.id\}`\}>/);
  assert.doesNotMatch(view, /<tr key=\{j\.id\}>/);
  // clicks on links and controls inside the row are left to them; Ctrl/Cmd and middle click open a new tab
  assert.match(row, /closest\(INTERACTIVE\)/);
  assert.match(row, /e\.ctrlKey \|\| e\.metaKey/);
  assert.match(row, /e\.button === 1/);
});
