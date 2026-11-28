import assert from 'node:assert/strict';
import { test } from 'node:test';

import { arrivalSlots, karachiClock, karachiDate, karachiHm, slotIso } from './arrival.ts';

// 2026-11-30 06:00 in Karachi = 01:00 UTC
const morning = new Date('2026-11-30T01:00:00Z');

test('slotIso builds Karachi time and refuses odd input', () => {
  assert.equal(slotIso('2026-11-30', '15:30'), '2026-11-30T15:30:00+05:00');
  assert.equal(slotIso('30-11-2026', '15:30'), null);
  assert.equal(slotIso('2026-11-30', '3pm'), null);
});

test('a future day offers every half hour from 8 AM to 9 PM', () => {
  const slots = arrivalSlots('2026-11-30', morning);
  assert.equal(slots.length, 27);
  assert.equal(slots[0]?.label, '8 AM');
  assert.equal(slots[1]?.label, '8:30 AM');
  assert.equal(slots.at(-1)?.label, '9 PM');
  assert.equal(slots[0]?.iso, '2026-11-30T08:00:00+05:00');
});

test('times that are too soon are left out', () => {
  // 10:00 Karachi = 05:00 UTC; the lead is 35 minutes, so 10:30 is too soon and 11 AM is the first slot
  const slots = arrivalSlots('2026-11-30', new Date('2026-11-30T05:00:00Z'));
  assert.equal(slots[0]?.label, '11 AM');
});

test('late in the day nothing is left', () => {
  assert.deepEqual(arrivalSlots('2026-11-30', new Date('2026-11-30T16:30:00Z')), []);
});

test('a day in the past or no day offers nothing', () => {
  assert.deepEqual(arrivalSlots('2026-11-29', morning), []);
  assert.deepEqual(arrivalSlots(null, morning), []);
});

test('a customer window keeps only the times inside it, ends included', () => {
  const slots = arrivalSlots('2026-11-30', morning, { from: '2026-11-30T16:00:00+05:00', to: '2026-11-30T18:00:00+05:00' });
  assert.deepEqual(slots.map((s) => s.label), ['4 PM', '4:30 PM', '5 PM', '5:30 PM', '6 PM']);
});

test('Karachi clock text does not depend on the phone time zone', () => {
  assert.equal(karachiClock('2026-11-30T12:00:00Z'), '5 PM');
  assert.equal(karachiClock('2026-11-30T03:30:00Z'), '8:30 AM');
  assert.equal(karachiClock(null), '');
  assert.equal(karachiClock('nope'), '');
  assert.equal(karachiHm('2026-11-30T12:00:00Z'), '17:00');
  assert.equal(karachiHm(undefined), null);
});

test("the Karachi day of a moment", () => {
  assert.equal(karachiDate("2026-11-30T20:00:00Z"), "2026-12-01"); // 01:00 the next morning in Karachi
  assert.equal(karachiDate("2026-11-30T05:00:00Z"), "2026-11-30");
  assert.equal(karachiDate(null), null);
});
