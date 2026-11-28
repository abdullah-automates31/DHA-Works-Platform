import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

// Admin improvement 28 Nov (migration 0082): the helpline number has one switch per app. The worker app must read ITS switch
// (helpline_worker_enabled), never the customer app's (helpline_enabled), or turning it off for workers would not work.

const HOOK = readFileSync(join(import.meta.dirname, 'useHelpline.ts'), 'utf8');

test('the worker app reads its own helpline switch', () => {
  assert.ok(HOOK.includes("'helpline_worker_enabled'"), 'useHelpline reads helpline_worker_enabled');
});

test('the worker app does not read the customer switch', () => {
  assert.ok(!/['"]helpline_enabled['"]/.test(HOOK), 'useHelpline must not read the customer key helpline_enabled');
});
