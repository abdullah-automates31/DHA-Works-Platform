// The real network module with a stand-in for NetInfo.
import assert from 'node:assert/strict';
import { mock, test } from 'node:test';

import { createScreen, loadSource, tick } from '../testing/hooks.ts';
import * as rules from '../features/network/rules.ts';

type Network = { onReconnect: (cb: () => unknown) => () => void; useOffline: () => boolean; useReconnectWhileFocused: (cb: () => unknown) => void };

function setup() {
  const screen = createScreen();
  const listeners: ((s: object) => void)[] = [];
  const network = loadSource(new URL('./network.ts', import.meta.url), {
    react: screen.react,
    'expo-router': screen.router,
    '@react-native-community/netinfo': { __esModule: true, default: { addEventListener: (l: (s: object) => void) => { listeners.push(l); } } },
    '@/features/network/rules': rules,
  }) as unknown as Network;
  return { screen, network, listeners, set: (online: boolean | null) => listeners.forEach((l) => l({ isConnected: online, isInternetReachable: online })) };
}

test('one NetInfo subscription however many screens subscribe, and an unsubscribed screen is not called', () => {
  const h = setup();
  let calls = 0;
  const cb = () => { calls++; };
  for (let i = 0; i < 50; i++) h.network.onReconnect(cb)();
  const stopOne = h.network.onReconnect(cb);
  const stopTwo = h.network.onReconnect(cb);
  assert.equal(h.listeners.length, 1);
  h.set(false);
  h.set(true);
  assert.equal(calls, 2);
  stopOne();
  stopOne(); // twice is harmless and does not remove the other screen, which passed the same function
  h.set(false);
  h.set(true);
  assert.equal(calls, 3);
  stopTwo();
  h.set(false);
  h.set(true);
  assert.equal(calls, 3);
});

test('a reload that throws or rejects does not stop the others and is never an unhandled rejection', async () => {
  const h = setup();
  const unhandled: unknown[] = [];
  const listen = (e: unknown) => unhandled.push(e);
  process.on('unhandledRejection', listen);
  let reached = 0;
  h.network.onReconnect(() => { throw new Error('sync'); });
  h.network.onReconnect(async () => { throw new Error('async'); });
  h.network.onReconnect(() => { reached++; });
  h.set(false);
  h.set(true);
  await tick();
  await tick();
  process.off('unhandledRejection', listen);
  assert.equal(reached, 1);
  assert.deepEqual(unhandled, []);
});

test('the reload runs only while the screen is in front, with the newest callback', () => {
  const h = setup();
  const seen: string[] = [];
  const render = (name: string) => h.screen.render(() => h.network.useReconnectWhileFocused(() => seen.push(name)));
  render('old');
  render('new');
  h.set(false);
  h.set(true);
  assert.deepEqual(seen, ['new']);
  h.screen.unmount();
  h.set(false);
  h.set(true);
  assert.deepEqual(seen, ['new']);
});

test('a short drop never shows the bar; a real one does, and it goes away at once', (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const h = setup();
  const shown = () => h.screen.render(h.network.useOffline);
  assert.equal(shown(), false);
  for (let i = 0; i < 5; i++) {
    h.set(false);
    t.mock.timers.tick(rules.SHOW_AFTER_MS - 1);
    h.set(true);
    t.mock.timers.tick(rules.SHOW_AFTER_MS * 2);
    assert.equal(shown(), false);
  }
  h.set(null); // unknown is not offline
  t.mock.timers.tick(rules.SHOW_AFTER_MS);
  assert.equal(shown(), false);
  h.set(false);
  t.mock.timers.tick(rules.SHOW_AFTER_MS);
  assert.equal(shown(), true);
  h.set(true);
  assert.equal(shown(), false);
  mock.reset();
});
