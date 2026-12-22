// SecureStore rejects values over ~2 KB and a Supabase session is larger, so a value is split
// into numbered chunks. Pure over a small key/value interface so it can be unit tested.
//
// Write, then flip. A value lives in one of two slots ("a" or "b") and `<key>.active` names the one that counts. A new value
// goes into the OTHER slot and the pointer moves only after every part is written, so an app killed (or a write refused)
// half-way leaves the previous session complete. Before, the old session was deleted first and such a moment signed the worker out.
//
//   <key>.active            'a' | 'b'
//   <key>.<slot>.chunks     how many parts
//   <key>.<slot>.<i>        the parts
//   <key>.chunks, <key>.<i> the layout of earlier app versions: read when there is no pointer, removed by the next write
export interface KeyValueStore {
  getItem(key: string): Promise<string | null>;
  setItem(key: string, value: string): Promise<void>;
  removeItem(key: string): Promise<void>;
}

const CHUNK_SIZE = 1800;
type Slot = 'a' | 'b';
const activeKey = (key: string) => `${key}.active`;
const slotBase = (key: string, slot: Slot) => `${key}.${slot}`;
const countKey = (base: string) => `${base}.chunks`;
const chunkKey = (base: string, i: number) => `${base}.${i}`;
const ignore = () => undefined;

export function createChunkedStorage(store: KeyValueStore, chunkSize = CHUNK_SIZE): KeyValueStore {
  // One operation at a time per key: two writes at once would fill the same slot, and a read during a flip could miss parts.
  const queues = new Map<string, Promise<unknown>>();
  function inTurn<T>(key: string, work: () => Promise<T>): Promise<T> {
    const result = (queues.get(key) ?? Promise.resolve()).then(work);
    queues.set(key, result.then(ignore, ignore));
    return result;
  }

  async function countOf(base: string): Promise<number | null> {
    const raw = await store.getItem(countKey(base));
    if (raw === null) return null;
    const count = Number.parseInt(raw, 10);
    return Number.isFinite(count) && count > 0 ? count : 0;
  }

  async function activeSlot(key: string): Promise<Slot | null> {
    const raw = await store.getItem(activeKey(key));
    return raw === 'a' || raw === 'b' ? raw : null;
  }

  async function read(base: string): Promise<string | null> {
    const count = await countOf(base);
    if (!count) return null;
    let value = '';
    for (let i = 0; i < count; i++) {
      const part = await store.getItem(chunkKey(base, i));
      if (part === null) return null; // a partial value is treated as no session
      value += part;
    }
    return value;
  }

  // The count goes last, so a clean-up that stops half-way can be finished by the next one.
  async function clear(base: string): Promise<void> {
    const count = await countOf(base);
    if (count === null) return;
    for (let i = 0; i < count; i++) await store.removeItem(chunkKey(base, i));
    await store.removeItem(countKey(base));
  }

  return {
    getItem: (key) =>
      inTurn(key, async () => {
        const slot = await activeSlot(key);
        return read(slot ? slotBase(key, slot) : key);
      }),

    setItem: (key, value) =>
      inTurn(key, async () => {
        const current = await activeSlot(key);
        const next: Slot = current === 'a' ? 'b' : 'a';
        const base = slotBase(key, next);
        const count = Math.max(1, Math.ceil(value.length / chunkSize));
        await clear(base); // left over from a write that stopped half-way
        // The count first: if a part fails, the next write knows what to clean up. Nothing reads this slot before the flip.
        await store.setItem(countKey(base), String(count));
        for (let i = 0; i < count; i++) {
          await store.setItem(chunkKey(base, i), value.slice(i * chunkSize, (i + 1) * chunkSize));
        }
        await store.setItem(activeKey(key), next);
        // The new value counts from here on. A clean-up that fails must not look like a failed save.
        if (current) await clear(slotBase(key, current)).catch(ignore);
        await clear(key).catch(ignore);
      }),

    removeItem: (key) =>
      inTurn(key, async () => {
        // The old layout first: without a pointer it would be read again. Every step is tried, then the first failure is reported.
        const steps = [() => clear(key), () => store.removeItem(activeKey(key)), () => clear(slotBase(key, 'a')), () => clear(slotBase(key, 'b'))];
        const failures: unknown[] = [];
        for (const step of steps) await step().catch((error: unknown) => failures.push(error));
        if (failures.length > 0) throw failures[0];
      }),
  };
}
