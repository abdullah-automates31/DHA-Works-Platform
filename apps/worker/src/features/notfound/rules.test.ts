import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

import { en } from '../../i18n/en.ts';
import { translate } from '../../i18n/translate.ts';
import { backAction, HOME_HREF } from './rules.ts';

const SRC = join(import.meta.dirname, '..', '..');
const SCREEN = readFileSync(join(SRC, 'components/NotFoundScreen.tsx'), 'utf8');
const ROUTE = readFileSync(join(SRC, 'app/+not-found.tsx'), 'utf8');

test('Go Back steps back when it can, and goes to the start when there is nothing to go back to', () => {
  assert.equal(backAction(true), 'back');
  assert.equal(backAction(false), 'home');
  assert.equal(HOME_HREF, '/');
});

test('the not-found route exists and shows the designed screen', () => {
  assert.ok(/NotFoundScreen/.test(ROUTE), 'src/app/+not-found.tsx renders NotFoundScreen');
});

test('every text key the screen uses exists in en.ts (a missing key would show as the key itself)', () => {
  const keys = [...SCREEN.matchAll(/\bt\(\s*'([^']+)'/g)].map((m) => m[1] ?? '');
  assert.ok(keys.length >= 5, 'the screen takes its words from en.ts');
  const missing = keys.filter((k) => translate(en, k) === k);
  assert.deepEqual(missing, []);
});

test('only the two big 404 digits ignore the phone font scale; every word keeps it, and the 404 graphic has a spoken label', () => {
  assert.equal((SCREEN.match(/allowFontScaling=\{false\}/g) ?? []).length, 2, 'just the two digits are fixed in size');
  assert.ok(!/maxFontSizeMultiplier|adjustsFontSizeToFit/.test(SCREEN), 'no text is capped or shrunk');
  assert.ok(/accessibilityLabel=\{t\('notFound\.codeLabel'\)\}/.test(SCREEN), 'the 404 graphic has a spoken label');
  assert.ok(/<Scroll\b/.test(SCREEN) && !/<ScrollView\b/.test(SCREEN), 'the page uses the shared Scroll so it clears the navigation buttons');
});
