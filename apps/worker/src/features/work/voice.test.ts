import assert from 'node:assert/strict';
import { test } from 'node:test';

import { saveVoice, type VoiceClient, type VoiceInput } from './voice.ts';

const NEW = 'u/new.m4a';
const input: VoiceInput = { newVoice: new ArrayBuffer(10), previousVoicePath: 'u/old.m4a' };
const lost = async () => { throw new TypeError('Network request failed'); };
const refused = async () => ({ error: { message: 'not allowed', code: 'P0001' } });
const fine = async () => ({ error: null });

function fake(over: Partial<VoiceClient> = {}) {
  const deleted: string[] = [];
  let uploads = 0;
  const client: VoiceClient = {
    uploadVoice: async () => { uploads++; return { path: NEW, error: null }; },
    deleteVoice: async (path) => { deleted.push(path); },
    savedVoice: async () => ({ path: 'u/old.m4a' }),
    ...over,
  };
  return { client, deleted, uploads: () => uploads };
}

test('saved: the replaced file and one left by an earlier try are removed, never the new one', async () => {
  const f = fake();
  assert.deepEqual(await saveVoice(f.client, { ...input, strayVoicePath: 'u/stray.m4a' }, fine), { step: 'saved', voicePath: NEW });
  assert.deepEqual(f.deleted, ['u/old.m4a', 'u/stray.m4a']);
});

test('refused, or lost and not on the profile: the new file is removed and the old one kept', async () => {
  for (const save of [refused, lost]) {
    const f = fake();
    const r = await saveVoice(f.client, input, save);
    assert.equal(r.step, 'save');
    assert.ok(!('uploadedPath' in r));
    assert.deepEqual(f.deleted, [NEW]);
  }
});

test('the answer was lost but the profile uses the new file: that is a success', async () => {
  const f = fake({ savedVoice: async () => ({ path: NEW }) });
  assert.deepEqual(await saveVoice(f.client, input, lost), { step: 'saved', voicePath: NEW });
  assert.deepEqual(f.deleted, ['u/old.m4a']);
});

test('nothing can be reached: the file is kept, and the next try uses it without a second upload', async () => {
  for (const savedVoice of [async () => null, lost]) {
    const f = fake({ savedVoice });
    const first = await saveVoice(f.client, input, lost);
    assert.equal(first.step === 'save' && first.uploadedPath, NEW);
    assert.deepEqual(f.deleted, []);
    assert.deepEqual(await saveVoice(f.client, { ...input, uploadedVoicePath: NEW }, fine), { step: 'saved', voicePath: NEW });
    assert.equal(f.uploads(), 1);
    assert.deepEqual(f.deleted, ['u/old.m4a']);
  }
});

test('a file already on the profile is never removed when a later try fails, and that try is not called a success', async () => {
  for (const save of [refused, lost]) {
    const f = fake({ savedVoice: async () => ({ path: NEW }) });
    const r = await saveVoice(f.client, { ...input, uploadedVoicePath: NEW }, save);
    assert.equal(r.step === 'save' && r.uploadedPath, NEW);
    assert.deepEqual(f.deleted, []);
  }
});

test('a clean-up that fails or hangs does not change or delay the answer', async () => {
  for (const deleteVoice of [() => new Promise(() => undefined), async () => { throw new Error('x'); }, () => { throw new Error('x'); }]) {
    assert.equal((await saveVoice(fake({ deleteVoice }).client, input, refused)).step, 'save');
    assert.equal((await saveVoice(fake({ deleteVoice }).client, input, fine)).step, 'saved');
  }
});

test('no new recording: only the details are saved and no file is touched', async () => {
  const f = fake();
  assert.deepEqual(await saveVoice(f.client, { newVoice: null, previousVoicePath: 'u/old.m4a' }, fine), { step: 'saved', voicePath: null });
  assert.equal((await saveVoice(f.client, { newVoice: null, previousVoicePath: 'u/old.m4a' }, lost)).step, 'save');
  assert.deepEqual([f.deleted, f.uploads()], [[], 0]);
});
