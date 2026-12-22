import { assertEquals } from "@std/assert";
import { BATCH, inBatches, nothing } from "./batches.ts";

const ids = (n: number) => Array.from({ length: n }, (_, i) => `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`);

Deno.test("500 ids are split, every id is handled once, and no batch makes an address over 4,000 characters", async () => {
  const seen: string[][] = [];
  const { total, errors } = await inBatches(ids(501), (b) => {
    seen.push(b);
    return Promise.resolve({ ...nothing(), claimed: b.length, sent: 1 });
  });
  assertEquals(seen.map((b) => b.length), [100, 100, 100, 100, 100, 1]);
  assertEquals(seen.flat(), ids(501));
  assertEquals(seen.every((b) => b.length <= BATCH && b.join(",").length < 4000), true);
  assertEquals([total.claimed, total.sent, errors], [501, 6, []]);
});

Deno.test("one failing batch does not stop the others, and is reported so the caller answers with an error", async () => {
  let n = 0;
  const { total, errors } = await inBatches(ids(250), (b) => ++n === 2 ? Promise.reject(new Error("claim failed")) : Promise.resolve({ ...nothing(), claimed: b.length }));
  assertEquals([total.claimed, errors], [150, ["claim failed"]]);
});

Deno.test("no ids: nothing runs", async () => {
  assertEquals(await inBatches([], () => Promise.reject(new Error("must not run"))), { total: nothing(), errors: [] });
});
