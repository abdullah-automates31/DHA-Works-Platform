import { assertEquals, assertFalse } from "@std/assert";
import { cleanEmail, type Deps, handle, type IssueResult, turnstileSkipAllowed, verifyTurnstile } from "./handler.ts";

function deps(over: Partial<Deps> & { issued?: string[] } = {}): Deps & { issued: string[]; checked: string[] } {
  const issued: string[] = [];
  const checked: string[] = [];
  return {
    issued,
    checked,
    verifyHuman: over.verifyHuman ?? ((t) => { checked.push(t); return Promise.resolve(t === "good"); }),
    issue: over.issue ?? ((e): Promise<IssueResult> => { issued.push(e); return Promise.resolve("ok"); }),
  };
}
const post = (body: unknown, method = "POST") =>
  new Request("http://x/", { method, body: method === "GET" ? undefined : typeof body === "string" ? body : JSON.stringify(body) });

Deno.test("only POST is accepted", async () => {
  assertEquals((await handle(post({}, "GET"), deps())).status, 405);
});

Deno.test("a big or broken body is refused before anything else", async () => {
  const d = deps();
  assertEquals((await handle(post("x".repeat(5000)), d)).status, 413);
  assertEquals((await handle(post("{not json"), d)).status, 400);
  assertEquals((await handle(post("[]"), d)).status, 400);
  assertEquals((await handle(post("null"), d)).status, 400);
  assertEquals(d.checked.length, 0);
  assertEquals(d.issued.length, 0);
});

Deno.test("a bad address is refused and Cloudflare is not asked", async () => {
  const d = deps();
  for (const email of [undefined, null, 5, "", "nobody", "a@b", "a b@c.io", "x".repeat(250) + "@y.io"]) {
    assertEquals((await handle(post({ email, turnstile: "good" }), d)).status, 400);
  }
  assertEquals(d.checked.length, 0);
  assertEquals(d.issued.length, 0);
});

Deno.test("no ticket without a passed Turnstile check: missing, wrong type, too long, or failed", async () => {
  const d = deps();
  for (const turnstile of [undefined, 7, null, "x".repeat(3000), "bad", ""]) {
    const r = await handle(post({ email: "admin@x.io", turnstile }), d);
    assertEquals(r.status, 403);
    assertEquals(await r.json(), { error: "security check failed" });
  }
  assertEquals(d.issued.length, 0);
});

Deno.test("a Cloudflare error counts as failed (closed)", async () => {
  const d = deps({ verifyHuman: () => Promise.reject(new Error("network")) });
  assertEquals((await handle(post({ email: "admin@x.io", turnstile: "good" }), d)).status, 403);
  assertEquals(d.issued.length, 0);
});

Deno.test("a passed check issues exactly one ticket for the cleaned address, and returns nothing to reuse", async () => {
  const d = deps();
  const r = await handle(post({ email: "  Admin@X.io ", turnstile: "good" }), d);
  assertEquals(r.status, 200);
  const text = await r.text();
  assertEquals(JSON.parse(text), { status: "ok" });
  assertFalse(text.includes("admin"), "the answer never repeats the address");
  assertEquals(d.issued, ["admin@x.io"]);
  assertEquals(r.headers.get("cache-control"), "no-store");
});

Deno.test("the answer is the same for any address (it never says who is an admin)", async () => {
  const a = await (await handle(post({ email: "admin@x.io", turnstile: "good" }), deps())).text();
  const b = await (await handle(post({ email: "stranger@elsewhere.org", turnstile: "good" }), deps())).text();
  assertEquals(a, b);
});

Deno.test("the hourly limit answers 429; a database error answers 500 and says nothing about why", async () => {
  assertEquals((await handle(post({ email: "a@x.io", turnstile: "good" }), deps({ issue: () => Promise.resolve("limit") }))).status, 429);
  const r = await handle(post({ email: "a@x.io", turnstile: "good" }), deps({ issue: () => Promise.reject(new Error("db down: secret detail")) }));
  assertEquals(r.status, 500);
  assertEquals(await r.json(), { error: "internal error" });
});

Deno.test("cleanEmail trims, lower-cases and rejects what is not an address", () => {
  assertEquals(cleanEmail("  A@B.io "), "a@b.io");
  assertEquals(cleanEmail("a@b"), null);
  assertEquals(cleanEmail(3), null);
});

Deno.test("the local skip works only with no secret AND a local project address", () => {
  assertEquals(turnstileSkipAllowed(undefined, "http://127.0.0.1:54321"), true);
  assertEquals(turnstileSkipAllowed(undefined, "http://kong:8000"), true);
  assertEquals(turnstileSkipAllowed("secret", "http://127.0.0.1:54321"), false, "a secret always turns the check on");
  assertEquals(turnstileSkipAllowed(undefined, "https://abcd.supabase.co"), false, "a hosted project never skips");
  assertEquals(turnstileSkipAllowed(undefined, undefined), false);
  assertEquals(turnstileSkipAllowed(undefined, "not a url"), false);
});

Deno.test("Turnstile: only an explicit success passes; a hosted project without a secret is closed", async () => {
  const mk = (res: () => Promise<Response>) => ({ fetch: res as unknown as typeof fetch, secret: "s", supabaseUrl: "https://abcd.supabase.co" });
  assertEquals(await verifyTurnstile(mk(() => Promise.resolve(new Response(JSON.stringify({ success: true })))), "t"), true);
  assertEquals(await verifyTurnstile(mk(() => Promise.resolve(new Response(JSON.stringify({ success: false })))), "t"), false);
  assertEquals(await verifyTurnstile(mk(() => Promise.resolve(new Response(JSON.stringify({ success: "true" })))), "t"), false);
  assertEquals(await verifyTurnstile(mk(() => Promise.resolve(new Response("nope", { status: 500 }))), "t"), false);
  assertEquals(await verifyTurnstile(mk(() => Promise.resolve(new Response("not json"))), "t"), false);
  assertEquals(await verifyTurnstile(mk(() => Promise.resolve(new Response(JSON.stringify({ success: true })))), ""), false, "an empty token fails");
  assertEquals(await verifyTurnstile({ fetch, secret: undefined, supabaseUrl: "https://abcd.supabase.co" }, "t"), false, "no secret on a hosted project: closed");
});
