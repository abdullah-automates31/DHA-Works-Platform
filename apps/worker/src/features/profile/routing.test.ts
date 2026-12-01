import assert from 'node:assert/strict';
import { test } from 'node:test';

import { allowedRoutes, changesNeededReason, identityComplete, isRouteAllowed, statusKind, type ProfileSnapshot } from './routing.ts';

const base: ProfileSnapshot = {
  role: 'worker',
  verification_status: 'incomplete',
  account_status: 'active',
  full_name: 'Usman Khan',
  phone: '+923214567890',
  cnic: '42101-5678901-3',
  gender: 'male',
  date_of_birth: '1994-03-14',
};
const with_ = (patch: Partial<ProfileSnapshot>): ProfileSnapshot => ({ ...base, ...patch });

test('no profile yet goes to About you', () => {
  assert.deepEqual(allowedRoutes(null), ['/about']);
  assert.equal(statusKind(null), null);
});

test('an incomplete identity stays on About you; a complete one moves on and may still edit', () => {
  assert.deepEqual(allowedRoutes(with_({ cnic: null })), ['/about']);
  assert.deepEqual(allowedRoutes(with_({ date_of_birth: null })), ['/about']);
  assert.deepEqual(allowedRoutes(base), ['/documents', '/references', '/work', '/about']);
  assert.deepEqual(allowedRoutes(with_({ verification_status: 'needs_changes' })), ['/documents', '/references', '/work', '/about']);
});

test('under review, visit HQ and rejected show the status screen', () => {
  for (const s of ['pending', 'visit_hq', 'rejected'] as const) {
    assert.deepEqual(allowedRoutes(with_({ verification_status: s })), ['/status'], s);
    assert.equal(statusKind(with_({ verification_status: s })), s);
  }
});

test('approved without areas must choose areas first; with areas goes home and may change them', () => {
  const approved = with_({ verification_status: 'approved' });
  assert.deepEqual(allowedRoutes(approved), ['/areas']);
  assert.deepEqual(allowedRoutes(approved, 0), ['/areas']);
  assert.deepEqual(allowedRoutes(approved, 3), ['/home', '/open-jobs', '/my-jobs', '/profile', '/notifications', '/areas', '/help', '/report', '/my-reports', '/introduction', '/dues', '/reviews', '/settings']);
});

test('areas do not matter before approval', () => {
  assert.deepEqual(allowedRoutes(with_({ verification_status: 'pending' }), 5), ['/status']);
  assert.deepEqual(allowedRoutes(base, 5), ['/documents', '/references', '/work', '/about']);
});

test('a suspended or wrong-role account never reaches the tabs', () => {
  assert.deepEqual(allowedRoutes(with_({ verification_status: 'approved', account_status: 'suspended' }), 3), ['/status', '/dues'], 'a suspended worker may only pay their dues');
  assert.deepEqual(allowedRoutes(with_({ verification_status: 'approved', role: 'resident' }), 3), ['/status']);
});

test('a suspended account is blocked whatever its status', () => {
  for (const s of ['incomplete', 'pending', 'approved'] as const) {
    const p = with_({ verification_status: s, account_status: 'suspended' });
    assert.deepEqual(allowedRoutes(p), ['/status', '/dues'], s);
    assert.equal(statusKind(p), 'suspended');
  }
});

test('only a suspended worker may open My Dues without being approved', () => {
  assert.equal(isRouteAllowed('/dues', allowedRoutes(with_({ verification_status: 'approved', account_status: 'suspended' }), 3)), true);
  assert.equal(isRouteAllowed('/dues', allowedRoutes(with_({ verification_status: 'pending' }))), false);
  assert.equal(isRouteAllowed('/dues', allowedRoutes(with_({ role: 'resident' }))), false);
  assert.equal(isRouteAllowed('/home', allowedRoutes(with_({ verification_status: 'approved', account_status: 'suspended' }), 3)), false);
});

test('a customer or staff account cannot use the worker app', () => {
  for (const role of ['resident', 'admin'] as const) {
    assert.deepEqual(allowedRoutes(with_({ role })), ['/status']);
    assert.equal(statusKind(with_({ role })), 'wrong_role');
  }
});

test('wrong role wins over suspension and status', () => {
  assert.equal(statusKind(with_({ role: 'resident', account_status: 'suspended', verification_status: 'rejected' })), 'wrong_role');
});

test('identityComplete needs all five fields', () => {
  assert.equal(identityComplete(base), true);
  for (const key of ['full_name', 'phone', 'cnic', 'gender', 'date_of_birth'] as const) {
    assert.equal(identityComplete(with_({ [key]: null })), false, key);
    assert.equal(identityComplete(with_({ [key]: '' })), false, key);
  }
});

test('a job screen is allowed below /job, and nothing else is matched loosely', () => {
  const tabs = allowedRoutes(with_({ verification_status: 'approved' }), 2);
  assert.equal(isRouteAllowed('/job/abc-123', tabs), true);
  assert.equal(isRouteAllowed('/home', tabs), true);
  assert.equal(isRouteAllowed('/jobs', tabs), false);
  assert.equal(isRouteAllowed('/jobx/1', tabs), false);
  assert.equal(isRouteAllowed('/job/', tabs), false);
  assert.equal(isRouteAllowed('/about', tabs), false);
  assert.equal(isRouteAllowed('/job/abc', allowedRoutes(with_({ verification_status: 'pending' }), 2)), false);
});

test('changes needed: the banner text is what staff wrote, and only when staff asked for changes', () => {
  assert.equal(changesNeededReason({ verification_status: 'needs_changes', verification_reason: '  Upload a clear photo of your CNIC.  ' }), 'Upload a clear photo of your CNIC.');
  // asked for changes but wrote nothing: an empty text (the banner then shows its general sentence)
  assert.equal(changesNeededReason({ verification_status: 'needs_changes', verification_reason: null }), '');
  assert.equal(changesNeededReason({ verification_status: 'needs_changes' }), '');
  // every other state shows no banner, even when an old reason is still stored
  for (const status of ['incomplete', 'pending', 'approved', 'visit_hq', 'rejected'] as const) {
    assert.equal(changesNeededReason({ verification_status: status, verification_reason: 'old reason' }), null, status);
  }
  assert.equal(changesNeededReason(null), null);
});

test('Settings and its sub-screens are for approved workers only', () => {
  const approved = with_({ verification_status: 'approved' });
  const allowed = allowedRoutes(approved, 2);
  assert.equal(isRouteAllowed('/settings', allowed), true);
  assert.equal(isRouteAllowed('/settings/personal', allowed), true);
  assert.equal(isRouteAllowed('/settings/', allowed), false);
  assert.equal(isRouteAllowed('/settingsx', allowed), false);
  for (const s of ['incomplete', 'pending', 'needs_changes', 'rejected'] as const) {
    assert.equal(isRouteAllowed('/settings', allowedRoutes(with_({ verification_status: s }), 2)), false, s);
    assert.equal(isRouteAllowed('/settings/personal', allowedRoutes(with_({ verification_status: s }), 2)), false, s);
  }
});

test('one due (/dues/<id>) opens for an approved and for a suspended worker, and for nobody else', () => {
  const approved = allowedRoutes(with_({ verification_status: 'approved' }), 3);
  const suspended = allowedRoutes(with_({ verification_status: 'approved', account_status: 'suspended' }), 3);
  assert.equal(isRouteAllowed('/dues/9b1f2c3d-0000-4000-8000-000000000001', approved), true);
  assert.equal(isRouteAllowed('/dues/9b1f2c3d-0000-4000-8000-000000000001', suspended), true);
  assert.equal(isRouteAllowed('/dues/', approved), false, 'an empty id is not a due');
  assert.equal(isRouteAllowed('/dues/x', allowedRoutes(with_({ verification_status: 'pending' }))), false);
  assert.equal(isRouteAllowed('/dues/x', allowedRoutes(with_({ role: 'resident' }))), false);
});

test('a voluntarily closed account (closed_at set) has its own status and the same lock as a suspension, but no My Dues', () => {
  const closed = with_({ verification_status: 'approved', account_status: 'suspended', closed_at: '2026-12-01T10:00:00Z' });
  assert.equal(statusKind(closed), 'closed');
  assert.deepEqual(allowedRoutes(closed, 3), ['/status']);
  assert.equal(isRouteAllowed('/home', allowedRoutes(closed, 3)), false);
  assert.equal(isRouteAllowed('/reviews', allowedRoutes(closed, 3)), false);
  assert.equal(isRouteAllowed('/settings/close-account', allowedRoutes(closed, 3)), false);
  // a disciplinary suspension (no closed_at) is unchanged
  assert.equal(statusKind(with_({ verification_status: 'approved', account_status: 'suspended', closed_at: null })), 'suspended');
  assert.equal(statusKind(with_({ verification_status: 'approved', account_status: 'suspended' })), 'suspended');
  // an active account never reads as closed, even with a stale marker
  assert.equal(statusKind(with_({ verification_status: 'approved', account_status: 'active', closed_at: '2026-12-01T10:00:00Z' })), null);
});

test('Ratings & reviews opens for an approved worker only', () => {
  assert.equal(isRouteAllowed('/reviews', allowedRoutes(with_({ verification_status: 'approved' }), 3)), true);
  assert.equal(isRouteAllowed('/reviews', allowedRoutes(with_({ verification_status: 'pending' }))), false);
  assert.equal(isRouteAllowed('/reviews', allowedRoutes(with_({ verification_status: 'approved', account_status: 'suspended' }), 3)), false);
  assert.equal(isRouteAllowed('/reviews', allowedRoutes(with_({ role: 'resident' }))), false);
});
