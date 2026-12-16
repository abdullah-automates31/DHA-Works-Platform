// Portal route guard: every admin surface must ask the database for a verified admin session itself, not only rely
// on the shared layout. Next.js keeps a layout mounted between client-side navigations, so a page that only trusts the
// layout is not re-checked after the account changes (suspended, demoted, emailed code older than 2 days).
import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const src = join(root, 'apps', 'admin', 'src');
const portal = join(src, 'app', '(portal)');
const features = join(src, 'features');

function walk(dir, out = []) {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p, out);
    else out.push(p);
  }
  return out;
}

const read = (file) => readFileSync(file, 'utf8');
const guarded = (text) => /requireAdmin\s*\(/.test(text);
const rel = (file) => relative(root, file).replaceAll('\\', '/');

/** Resolve the files a page imports from @/features (only those can carry the guard for a thin page). */
function featureFiles(text) {
  const out = [];
  for (const m of text.matchAll(/from\s+['"]@\/features\/([^'"]+)['"]/g)) {
    const base = join(features, m[1]);
    for (const candidate of [base + '.tsx', base + '.ts', join(base, 'index.tsx'), join(base, 'index.ts')]) {
      try {
        if (statSync(candidate).isFile()) {
          out.push(candidate);
          break;
        }
      } catch {
        // not this extension
      }
    }
  }
  return out;
}

test('every portal page is admin-gated directly or through the view it renders', () => {
  const pages = walk(portal).filter((f) => f.endsWith('page.tsx'));
  assert.ok(pages.length > 20, 'the portal pages were found');
  for (const page of pages) {
    const text = read(page);
    const throughView = featureFiles(text).some((f) => guarded(read(f)));
    assert.ok(guarded(text) || throughView, `${rel(page)} must call requireAdmin() (directly or in its view)`);
  }
});

test('the shared portal layout is admin-gated', () => {
  assert.ok(guarded(read(join(portal, 'layout.tsx'))), 'app/(portal)/layout.tsx calls requireAdmin()');
});

test('every portal route handler is admin-gated', () => {
  const routes = walk(portal).filter((f) => f.endsWith('route.ts'));
  assert.ok(routes.length >= 2, 'the portal route handlers were found');
  for (const route of routes) assert.ok(guarded(read(route)), `${rel(route)} must call requireAdmin()`);
});

test('no portal page, view or action uses the session-only check', () => {
  for (const file of [...walk(portal), ...walk(features)]) {
    if (!file.endsWith('.ts') && !file.endsWith('.tsx')) continue;
    assert.doesNotMatch(read(file), /requireSession\s*\(/, `${rel(file)} must use requireAdmin() instead of requireSession()`);
  }
});

test('every feature that asks for the session calls requireAdmin', () => {
  for (const file of walk(features)) {
    if (!file.endsWith('.tsx') && !file.endsWith('.ts')) continue;
    const text = read(file);
    if (!/from\s+['"]@\/lib\/auth['"]/.test(text)) continue;
    assert.match(text, /import\s*\{[^}]*requireAdmin[^}]*\}\s*from\s*['"]@\/lib\/auth['"]/, `${rel(file)} must import requireAdmin`);
    assert.ok(guarded(text), `${rel(file)} must call requireAdmin()`);
  }
});
