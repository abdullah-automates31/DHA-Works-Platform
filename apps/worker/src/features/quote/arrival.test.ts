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

test('a future day offers every half hour of the day, midnight to 23:30', () => {
  const slots = arrivalSlots('2026-12-05', morning);
  assert.equal(slots.length, 48);
  assert.equal(slots[0]?.label, '12 AM');
  assert.equal(slots[1]?.label, '12:30 AM');
  assert.equal(slots.at(-1)?.label, '11:30 PM');
  assert.equal(slots[0]?.iso, '2026-12-05T00:00:00+05:00');
});

test('posted at 9:33 PM, the worker can still arrive that night, 30 minutes or more ahead', () => {
  // 21:33 Karachi = 16:33 UTC; the lead is 35 minutes, so 22:08 is the earliest and 10:30 PM the first half-hour slot
  const slots = arrivalSlots('2026-11-30', new Date('2026-11-30T16:33:00Z'));
  assert.deepEqual(slots.map((s) => s.label), ['10:30 PM', '11 PM', '11:30 PM']);
});

test('times that are too soon are left out', () => {
  // 10:00 Karachi = 05:00 UTC; the lead is 35 minutes, so 10:30 is too soon and 11 AM is the first slot
  const slots = arrivalSlots('2026-11-30', new Date('2026-11-30T05:00:00Z'));
  assert.equal(slots[0]?.label, '11 AM');
});

test('very late in the day nothing is left', () => {
  // 23:10 Karachi = 18:10 UTC: 23:45 is the earliest, and the day has no slot after 23:30
  assert.deepEqual(arrivalSlots('2026-11-30', new Date('2026-11-30T18:10:00Z')), []);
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

test('a time typed by hand: any minute, with the same limits as the chips', async () => {
  const { customSlot } = await import('./arrival.ts');
  const ok = customSlot('2026-11-30', { hour: '3', minute: '10', pm: true }, morning);
  assert.equal(ok.ok && ok.slot.iso, '2026-11-30T15:10:00+05:00');
  assert.equal(ok.ok && ok.slot.label, '3:10 PM');
  const problem = (hour: string, minute: string, pm: boolean, now = morning, range = {}) => {
    const r = customSlot('2026-11-30', { hour, minute, pm }, now, range);
    return r.ok ? 'ok' : r.problem;
  };
  assert.equal(problem('', '10', true), 'incomplete');
  assert.equal(problem('13', '10', true), 'invalid');
  assert.equal(problem('3', '75', true), 'invalid');
  assert.equal(problem('7', '30', false, new Date('2026-11-29T20:00:00Z')), 'ok'); // 7:30 AM is allowed now (no daytime limit)
  assert.equal(problem('9', '30', true), 'ok'); // 9:30 PM is allowed
  assert.equal(problem('11', '45', true), 'ok'); // 11:45 PM is allowed
  assert.equal(problem('10', '10', false, new Date('2026-11-30T05:00:00Z')), 'soon'); // 10:00 now, 10:10 is too soon
  assert.equal(problem('5', '15', true, morning, { from: '2026-11-30T16:00:00+05:00', to: '2026-11-30T18:00:00+05:00' }), 'ok');
  assert.equal(problem('7', '15', true, morning, { from: '2026-11-30T16:00:00+05:00', to: '2026-11-30T18:00:00+05:00' }), 'range');
});

test('only five quick times are offered', async () => {
  const { quickSlots } = await import('./arrival.ts');
  const labels = (now: Date, range = {}) => quickSlots(arrivalSlots('2026-11-30', now, range)).map((s) => s.label);
  assert.deepEqual(labels(morning), ['9 AM', '11 AM', '2 PM', '4 PM', '6 PM']);
  // 3 PM Karachi (10:00 UTC): 9 AM, 11 AM and 2 PM are gone, so five are spread over 4 PM to 11:30 PM
  const afternoon = labels(new Date('2026-11-30T10:00:00Z'));
  assert.equal(afternoon.length, 5);
  assert.equal(afternoon[0], '4 PM');
  assert.equal(afternoon[4], '11:30 PM');
  // a customer window of 4 PM to 6 PM has exactly five half-hour times, all shown
  assert.deepEqual(labels(morning, { from: '2026-11-30T16:00:00+05:00', to: '2026-11-30T18:00:00+05:00' }), ['4 PM', '4:30 PM', '5 PM', '5:30 PM', '6 PM']);
  assert.deepEqual(labels(new Date('2026-11-30T15:00:00Z')).length <= 5, true);
});
