import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

import { en } from './en.ts';

// A text with a {placeholder} must always be given its values. This showed "{fee}" and "{keep}" on the Your work step
// (6 Dec 2026): a text written for the cash screen was shown on another screen with no values. This reads every t('key')
// call that passes no values and fails if that text still holds a {placeholder}.
const SRC = join(import.meta.dirname, '..');

function files(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const p = join(dir, e.name);
    if (e.isDirectory()) return files(p);
    return /\.tsx?$/.test(e.name) && !/\.test\.ts$/.test(e.name) ? [p] : [];
  });
}

function lookup(key: string): unknown {
  return key.split('.').reduce<unknown>((o, k) => (o && typeof o === 'object' ? (o as Record<string, unknown>)[k] : undefined), en);
}

test('no screen shows a raw {placeholder}: every t(key) without values points at a text with none', () => {
  const bad: string[] = [];
  let checked = 0;
  for (const f of files(SRC)) {
    const text = readFileSync(f, 'utf8');
    for (const m of text.matchAll(/\bt\(\s*'([A-Za-z0-9_.]+)'\s*\)/g)) {
      const value = lookup(m[1]!);
      if (typeof value !== 'string') continue;
      checked++;
      if (/\{[A-Za-z0-9_]+\}/.test(value)) bad.push(`${f.slice(SRC.length + 1)}: t('${m[1]}') -> ${value}`);
    }
  }
  assert.ok(checked > 100, `the scan really read the calls (${checked})`);
  assert.deepEqual(bad, []);
});

test('the Your work step asks no visit fee and shows no fee note', () => {
  const work = readFileSync(join(SRC, 'app/(app)/work.tsx'), 'utf8');
  assert.ok(!/visitFee|work\.feeNote|parseFee/.test(work), 'no visit fee field or fee note on the step');
  assert.equal((en.work as Record<string, unknown>).visitFee, undefined);
});

test('the Your work step keeps Submit disabled until trades and areas are chosen', () => {
  const work = readFileSync(join(SRC, 'app/(app)/work.tsx'), 'utf8');
  assert.ok(/disabled=\{!ready\}/.test(work), 'the button is disabled while not ready');
  assert.ok(/canSubmitWork\(selected, areaSel\)/.test(work), 'ready comes from the trade and area rule');
});
