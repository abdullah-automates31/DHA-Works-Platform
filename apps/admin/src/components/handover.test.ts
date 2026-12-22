import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

import { HANDOVER_MS, toKeep } from './handover.ts';

const SRC = join(import.meta.dirname, '..');
const read = (p: string) => readFileSync(join(SRC, p), 'utf8');

test('a message is handed over only right after the success and on the same page', () => {
  const last = { text: 'Approved.', at: 1000, path: '/requests' };
  assert.equal(toKeep(last, 1200, '/requests'), 'Approved.');
  assert.equal(toKeep(last, 1000 + HANDOVER_MS, '/requests'), null, 'it was on screen long enough');
  assert.equal(toKeep(last, 1200, '/dues'), null, 'the person moved on');
  assert.equal(toKeep(null, 1200, '/requests'), null);
});

test('every form that runs a server action keeps its success message', () => {
  const files = readdirSync(SRC, { recursive: true, encoding: 'utf8' }).filter((f) => f.endsWith('.tsx') || f.endsWith('.ts')).map((f) => f.replace(/\\/g, '/'));
  const forms = files.filter((f) => !f.startsWith('app/') && !f.endsWith('.test.ts') && /useActionState\(/.test(read(f)));
  assert.ok(forms.includes('components/FormKit.tsx') && forms.includes('features/reports/ReportDecision.tsx'), forms.join());
  // these actions always finish with a redirect, and the next page shows the message
  const redirecting = ['features/verification/DecisionForm.tsx', 'features/verification/ReopenForm.tsx', 'features/settings/DeleteCategoryButton.tsx'];
  // this form always stays on its page
  const staying = ['features/settings/RulesForm.tsx'];
  for (const f of forms) if (![...redirecting, ...staying].includes(f)) assert.match(read(f), /useKeptNotice\(\)/, f);
  assert.match(read('app/(portal)/layout.tsx'), /<KeptNotice \/>/);
});
