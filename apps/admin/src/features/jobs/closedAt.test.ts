import assert from 'node:assert/strict';
import test from 'node:test';
import { closedAt } from './parse.ts';

const at = '2026-12-06T10:00:00+00:00';

test('a closed job shows when it closed, whoever closed it', () => {
  // these are the event names the database writes (0011, 0008, 0041, 0088)
  for (const type of ['expired', 'cancelled', 'cancelled_by_staff', 'closed_no_visit']) {
    assert.equal(closedAt([{ type: 'posted', at: '2026-12-05T10:00:00+00:00' }, { type, at }]), at, type);
  }
  assert.equal(closedAt([{ type: 'cancellation_requested', at }]), null);
  assert.equal(closedAt([]), null);
});
