import assert from 'node:assert/strict';
import { test } from 'node:test';
import { doneText, noteCaption, NOTE_LABEL, parseDone, safeJobCode } from './cancellationRules.ts';

test('only approved and declined are accepted as a confirmation', () => {
  assert.equal(parseDone('approved'), 'approved');
  assert.equal(parseDone('declined'), 'declined');
  assert.equal(parseDone('<script>'), null);
  assert.equal(parseDone(undefined), null);
  assert.equal(parseDone(['approved']), null);
});

test('a job code from the address must look like a job code', () => {
  assert.equal(safeJobCode('DW-2859'), 'DW-2859');
  assert.equal(safeJobCode('DW-2859<b>'), null);
  assert.equal(safeJobCode('dw-1'), null);
  assert.equal(safeJobCode(null), null);
});

test('the confirmation says what happened and where the note went', () => {
  assert.match(doneText('approved', 'DW-2859'), /^Approved for DW-2859\. The job is cancelled and both people have been told/);
  assert.match(doneText('declined', 'DW-2859'), /^Declined for DW-2859\. The requester has been told your note/);
  assert.match(doneText('declined', null), /^Declined\. /);
  assert.match(doneText('approved', null), /saved as the reason/);
});

test('the note label tells staff the requester sees it', () => {
  assert.match(NOTE_LABEL, /requester sees it/);
  assert.match(NOTE_LABEL, /needed to decline/);
});

test('a saved note is named for what it is', () => {
  assert.equal(noteCaption('declined', 'Usman One'), 'Note sent to Usman One');
  assert.equal(noteCaption('approved', 'Usman One'), 'Reason kept on the job');
  assert.equal(noteCaption('withdrawn', 'Usman One'), null);
  assert.equal(noteCaption('pending', 'Usman One'), null);
});

test('two buttons, each with a reason (owner, 16 Dec): no Decision dropdown on either screen', async () => {
  const { readFileSync } = await import('node:fs');
  const { join } = await import('node:path');
  const { CANCEL_JOB, CARRY_ON, CANCEL_REASON_LABEL, CARRY_ON_REASON_LABEL } = await import('./cancellationRules.ts');
  assert.equal(CANCEL_JOB, 'Cancel job');
  assert.equal(CARRY_ON, 'Job carries on');
  assert.match(CARRY_ON_REASON_LABEL, /requester sees it/);
  assert.match(CANCEL_REASON_LABEL, /Reason/);
  const read = (p: string) => readFileSync(join(import.meta.dirname, p), 'utf8');
  for (const file of ['CancellationsView.tsx', 'JobView.tsx']) {
    const src = read(file);
    assert.doesNotMatch(src, /name: 'decision', kind: 'select'/, `${file}: no dropdown`);
    assert.match(src, /<CancelDecision\b/, `${file}: uses the two-button decision`);
  }
  const decision = read('CancelDecision.tsx');
  assert.equal((decision.match(/required: true/g) ?? []).length, 2, 'both reasons are required');
  assert.match(read('CancellationsView.tsx'), /<CancelFacts\b/, 'the list shows job, customer, worker and visit time first');
  assert.match(read('actions.ts'), /if \(needReason\(note\)\)/, 'the server also needs a reason for both');
});
