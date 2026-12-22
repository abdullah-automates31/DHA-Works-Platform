import { assertEquals } from "@std/assert";
import { type ClaimedFile, cleanup } from "./cleanup.ts";

const run = async (files: ClaimedFile[], remove = (_b: string, _n: string[]) => Promise.resolve<string | null>(null)) => {
  const removed: [string, string[]][] = [];
  let settled = 0;
  const result = await cleanup({
    claim: () => Promise.resolve(files),
    remove: (b, n) => (removed.push([b, n]), remove(b, n)),
    settle: () => (settled++, Promise.resolve({ deleted: files.length, not_deleted: 0 })),
  });
  return { result, removed, settled };
};

Deno.test("switch off (nothing claimed): storage is not touched", async () => {
  const { result, removed, settled } = await run([]);
  assertEquals([result, removed, settled], [{ claimed: 0, deleted: 0, not_deleted: 0, errors: [] }, [], 0]);
});

Deno.test("files are removed bucket by bucket, then settled once", async () => {
  const { removed, settled } = await run([
    { bucket_id: "job-media", name: "a" }, { bucket_id: "dues-proof", name: "b" }, { bucket_id: "job-media", name: "c" },
  ]);
  assertEquals([removed, settled], [[["job-media", ["a", "c"]], ["dues-proof", ["b"]]], 1]);
});

Deno.test("evidence buckets are never touched, whatever is handed out", async () => {
  const { removed, result } = await run([{ bucket_id: "identity", name: "a" }, { bucket_id: "report-media", name: "b" }]);
  assertEquals([removed, result.errors.length], [[], 2]);
});

Deno.test("more than 50 files: nothing is deleted", async () => {
  const { removed, result } = await run(Array.from({ length: 51 }, (_, i) => ({ bucket_id: "job-media", name: `${i}` })));
  assertEquals([removed, result.errors.length], [[], 1]);
});

Deno.test("a failing bucket does not stop the others, and the run is still settled", async () => {
  const { removed, settled, result } = await run(
    [{ bucket_id: "job-media", name: "a" }, { bucket_id: "dues-proof", name: "b" }],
    (b) => b === "job-media" ? Promise.reject(new Error("storage down")) : Promise.resolve(null),
  );
  assertEquals([removed.length, settled, result.errors], [2, 1, ["job-media: storage down"]]);
});
