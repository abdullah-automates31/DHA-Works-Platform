import assert from 'node:assert/strict';
import { test } from 'node:test';

import { createChunkedStorage, type KeyValueStore } from './chunkedStorage.ts';

function memoryStore(): KeyValueStore & { map: Map<string, string> } {
  const map = new Map<string, string>();
  return {
    map,
    getItem: async (k) => map.get(k) ?? null,
    setItem: async (k, v) => void map.set(k, v),
    removeItem: async (k) => void map.delete(k),
  };
}

test('round-trips a value larger than one chunk', async () => {
  const mem = memoryStore();
  const storage = createChunkedStorage(mem, 10);
  const value = 'x'.repeat(95) + 'END';
  await storage.setItem('session', value);
  assert.equal(await storage.getItem('session'), value);
  assert.ok([...mem.map.entries()].filter(([k]) => !k.endsWith('.chunks')).every(([, v]) => v.length <= 10));
});

test('returns null when nothing is stored', async () => {
  assert.equal(await createChunkedStorage(memoryStore()).getItem('nope'), null);
});

test('overwriting with a shorter value leaves no stale chunks', async () => {
  const mem = memoryStore();
  const storage = createChunkedStorage(mem, 4);
  await storage.setItem('k', 'a'.repeat(20));
  await storage.setItem('k', 'bb');
  assert.equal(await storage.getItem('k'), 'bb');
  assert.deepEqual([...mem.map.keys()].sort(), ['k.active', 'k.b.0', 'k.b.chunks'], 'only the new value is left on the phone');
});

test('removeItem deletes every chunk', async () => {
  const mem = memoryStore();
  const storage = createChunkedStorage(mem, 4);
  await storage.setItem('k', 'abcdefghij');
  await storage.removeItem('k');
  assert.equal(mem.map.size, 0);
  assert.equal(await storage.getItem('k'), null);
});

test('a missing chunk is treated as no session', async () => {
  const mem = memoryStore();
  const storage = createChunkedStorage(mem, 4);
  await storage.setItem('k', 'abcdefghij');
  assert.ok(mem.map.delete('k.a.1'));
  assert.equal(await storage.getItem('k'), null);
});

test('an empty string round-trips', async () => {
  const storage = createChunkedStorage(memoryStore(), 4);
  await storage.setItem('k', '');
  assert.equal(await storage.getItem('k'), '');
});

// ---- write, then flip -------------------------------------------------------------------------------------------------------

/** Puts a value in the layout of the app versions before the two slots. */
function seedOldLayout(map: Map<string, string>, key: string, parts: string[]) {
  parts.forEach((p, i) => map.set(`${key}.${i}`, p));
  map.set(`${key}.chunks`, String(parts.length));
}

/** A store whose nth write (or every delete) fails, like a phone that kills the app or a full keystore. */
function failing(mem: ReturnType<typeof memoryStore>, fail: { write?: number; deletes?: boolean }): KeyValueStore {
  let writes = 0;
  return {
    getItem: mem.getItem,
    setItem: async (k, v) => {
      if (++writes === fail.write) throw new Error('write failed');
      await mem.setItem(k, v);
    },
    removeItem: async (k) => {
      if (fail.deletes) throw new Error('delete failed');
      await mem.removeItem(k);
    },
  };
}

test('a session saved by an earlier app version is still read, so an update signs nobody out', async () => {
  const mem = memoryStore();
  seedOldLayout(mem.map, 'k', ['abcd', 'efgh', 'ij']);
  const storage = createChunkedStorage(mem, 4);
  assert.equal(await storage.getItem('k'), 'abcdefghij');
  await storage.setItem('k', 'new value');
  assert.equal(await storage.getItem('k'), 'new value');
  assert.ok(![...mem.map.keys()].some((x) => /^k\.(\d+|chunks)$/.test(x)), 'the old layout is gone after the first save');
});

test('a save that fails at ANY step leaves the previous session complete', async () => {
  for (const old of ['slots', 'earlier version'] as const) {
    // count + 3 parts + pointer = 5 writes
    for (let write = 1; write <= 5; write++) {
      const mem = memoryStore();
      if (old === 'slots') await createChunkedStorage(mem, 4).setItem('k', 'the old session');
      else seedOldLayout(mem.map, 'k', ['the ', 'old ', 'sess', 'ion']);
      await assert.rejects(createChunkedStorage(failing(mem, { write }), 4).setItem('k', 'new session!'), /write failed/);
      // a new start of the app
      const again = createChunkedStorage(mem, 4);
      assert.equal(await again.getItem('k'), 'the old session', `${old}, write ${write}`);
      await again.setItem('k', 'next');
      assert.equal(await again.getItem('k'), 'next');
      assert.equal(mem.map.size, 3, 'the half-written parts are cleaned up by the next save');
    }
  }
});

test('a clean-up that fails after the save is not a failed save', async () => {
  const mem = memoryStore();
  await createChunkedStorage(mem, 4).setItem('k', 'the old session');
  await createChunkedStorage(failing(mem, { deletes: true }), 4).setItem('k', 'new');
  assert.equal(await createChunkedStorage(mem, 4).getItem('k'), 'new');
});

test('removeItem clears both slots and the old layout', async () => {
  const mem = memoryStore();
  const storage = createChunkedStorage(mem, 4);
  await storage.setItem('k', 'one session');
  await createChunkedStorage(failing(mem, { write: 3 }), 4).setItem('k', 'half a session').catch(() => undefined);
  seedOldLayout(mem.map, 'k', ['old', 'er']);
  await storage.removeItem('k');
  assert.deepEqual([...mem.map.keys()], []);
  assert.equal(await storage.getItem('k'), null);
});

test('removeItem that cannot delete says so', async () => {
  const mem = memoryStore();
  await createChunkedStorage(mem, 4).setItem('k', 'v');
  await assert.rejects(createChunkedStorage(failing(mem, { deletes: true }), 4).removeItem('k'), /delete failed/);
});

test('saves, reads and removals at the same moment do not mix', async () => {
  const mem = memoryStore();
  const storage = createChunkedStorage(mem, 4);
  await storage.setItem('k', 'the first value');
  const [, , read] = await Promise.all([storage.setItem('k', 'the second value'), storage.setItem('k', 'the third'), storage.getItem('k')]);
  assert.equal(read, 'the third');
  await Promise.all([storage.setItem('k', 'the fourth value'), storage.removeItem('k')]);
  assert.equal(mem.map.size, 0);
});

test('every key is one the phone accepts (letters, digits, dot, dash, underscore)', async () => {
  const mem = memoryStore();
  await createChunkedStorage(mem, 4).setItem('sb-abc-auth-token', 'a longer value');
  assert.ok([...mem.map.keys()].every((k) => /^[\w.-]+$/.test(k)));
});
