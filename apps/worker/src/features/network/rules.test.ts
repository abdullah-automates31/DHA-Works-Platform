import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

import { cameBack, isOffline, SHOW_AFTER_MS } from './rules.ts';

test('offline only when the phone says so for sure', () => {
  assert.equal(isOffline({ isConnected: false, isInternetReachable: null }), true, 'no network at all');
  assert.equal(isOffline({ isConnected: true, isInternetReachable: false }), true, 'Wi-Fi or data without internet');
  assert.equal(isOffline({ isConnected: true, isInternetReachable: true }), false);
  assert.equal(isOffline({ isConnected: true, isInternetReachable: null }), false, 'not checked yet counts as online');
  assert.equal(isOffline({ isConnected: null, isInternetReachable: null }), false, 'unknown at start: no bar');
});

test('the screen reloads only when the connection comes back', () => {
  assert.equal(cameBack(true, false), true);
  assert.equal(cameBack(false, false), false);
  assert.equal(cameBack(false, true), false);
  assert.equal(cameBack(true, true), false);
});

test('a short drop does not flash the bar', () => {
  assert.ok(SHOW_AFTER_MS >= 1000 && SHOW_AFTER_MS <= 3000);
});

test('the bar is on every screen and the screens reload when the connection is back', () => {
  const src = (p: string) => readFileSync(join(import.meta.dirname, '..', '..', p), 'utf8');
  assert.ok(src('app/_layout.tsx').includes('<OfflineBanner />'), 'the root layout shows the offline bar');
  assert.ok(src('components/OfflineBanner.tsx').includes('pointerEvents="none"'), 'the bar never blocks a tap');
  assert.ok(src('lib/usePaged.ts').includes('useReconnectWhileFocused('), 'paged lists reload');
  assert.ok(src('features/live/useLiveRefresh.ts').includes('useReconnectWhileFocused('), 'live screens reload');
  assert.ok(src('lib/profile.tsx').includes('onReconnect('), 'the profile reloads');
  // one NetInfo subscription for the whole app
  const users = ['lib/network.ts', 'lib/usePaged.ts', 'lib/profile.tsx', 'features/live/useLiveRefresh.ts', 'components/OfflineBanner.tsx']
    .filter((p) => src(p).includes('addEventListener(') && src(p).includes('NetInfo'));
  assert.deepEqual(users, ['lib/network.ts']);
});
