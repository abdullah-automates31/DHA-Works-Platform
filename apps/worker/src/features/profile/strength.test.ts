import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { profileStrength, STRENGTH_ROUTE, type StrengthInput } from './strength.ts';

const FULL: StrengthInput = { fullName: 'Usman Ali', phone: '+923001234567', cnic: '42101-1234567-1', hasPhoto: true, tradeCount: 2, areaCount: 3, about: 'Plumber', experienceYears: 8, hasVoiceIntro: true };

test('everything present is 100%', () => {
  const s = profileStrength(FULL);
  assert.equal(s.percent, 100);
  assert.deepEqual(s.todo, []);
  assert.equal(s.requiredComplete, true);
  assert.equal(s.items.length, 9);
});

test('an approved worker has every required item, so the three optional ones decide the number', () => {
  const s = profileStrength({ ...FULL, about: '', experienceYears: null, hasVoiceIntro: false });
  assert.equal(s.percent, 67); // 6 of 9
  assert.deepEqual(s.todo, ['about', 'experience', 'voice']);
  assert.equal(s.requiredComplete, true);
});

test('each optional item adds the same share', () => {
  assert.equal(profileStrength({ ...FULL, about: '', experienceYears: null }).percent, 78); // 7 of 9
  assert.equal(profileStrength({ ...FULL, hasVoiceIntro: false }).percent, 89); // 8 of 9
  assert.deepEqual(profileStrength({ ...FULL, hasVoiceIntro: false }).todo, ['voice']);
});

test('a missing required item shows up as incomplete, and is never listed as an improvement', () => {
  const s = profileStrength({ ...FULL, hasPhoto: false, areaCount: 0 });
  assert.equal(s.requiredComplete, false);
  assert.equal(s.percent, 78);
  assert.deepEqual(s.todo, []);
});

test('blank text and zero experience', () => {
  assert.equal(profileStrength({ ...FULL, about: '   ' }).items.find((i) => i.key === 'about')!.done, false);
  assert.equal(profileStrength({ ...FULL, experienceYears: 0 }).items.find((i) => i.key === 'experience')!.done, true, '0 years is an answer');
  assert.equal(profileStrength({ ...FULL, fullName: null, phone: undefined, cnic: '' }).requiredComplete, false);
});

test('each improvement points at the screen where it is fixed', () => {
  assert.equal(STRENGTH_ROUTE.about, '/introduction');
  assert.equal(STRENGTH_ROUTE.voice, '/introduction');
  assert.equal(STRENGTH_ROUTE.experience, '/settings/professional');
});

test('it is display only: no matching, ranking, verification or eligibility code reads it', () => {
  for (const file of ['../feed/rules.ts', '../profile/routing.ts', '../quote/rules.ts']) {
    let source = '';
    try {
      source = readFileSync(new URL(file, import.meta.url), 'utf8');
    } catch {
      continue;
    }
    assert.equal(/profileStrength|strength/i.test(source), false, file);
  }
});
