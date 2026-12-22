import { assertEquals, assertRejects } from "@std/assert";
import { FCM_TIMEOUT_MS, send } from "./fcm.ts";

async function fakeAccount() {
  const pair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(
    await crypto.subtle.exportKey("pkcs8", pair.privateKey),
  );
  const body = btoa(String.fromCharCode(...der)).match(/.{1,64}/g)!.join("\n");
  return {
    project_id: "fake",
    client_email: "fake@test.dev",
    private_key:
      `-----BEGIN PRIVATE KEY-----\n${body}\n-----END PRIVATE KEY-----`,
  };
}

const msg = { title: "t", body: "b", data: {} };

/** Runs one send with a fake Google; every time limit asked for is recorded and can be made to run out at once. */
async function withGoogle(
  hang: "token" | "message" | null,
  run: () => Promise<unknown>,
) {
  const realFetch = globalThis.fetch;
  const realTimeout = AbortSignal.timeout;
  const limits: number[] = [];
  AbortSignal.timeout = (ms: number) => {
    limits.push(ms);
    const c = new AbortController();
    if (hang) {
      setTimeout(
        () => c.abort(new DOMException("too slow", "TimeoutError")),
        5,
      );
    }
    return c.signal;
  };
  globalThis.fetch = ((url: string | URL | Request, init?: RequestInit) => {
    const isToken = String(url).includes("oauth2.googleapis.com");
    if (hang === (isToken ? "token" : "message")) {
      return new Promise((_, reject) => {
        // Without a signal this would never settle: Deno then fails the test ("Promise resolution is still pending").
        init?.signal?.addEventListener(
          "abort",
          () => reject(init.signal!.reason),
        );
      });
    }
    return Promise.resolve(
      Response.json(
        isToken ? { access_token: "tok", expires_in: 3600 } : { name: "ok" },
      ),
    );
  }) as typeof fetch;
  try {
    await run();
  } finally {
    globalThis.fetch = realFetch;
    AbortSignal.timeout = realTimeout;
  }
  return limits;
}

// Order matters: the access token is cached after the first success, so the hung token call comes first.
Deno.test("a hung Google sign-in call ends with an error instead of waiting for ever", async () => {
  const sa = await fakeAccount();
  await withGoogle("token", async () => {
    await assertRejects(() => send(sa, "device", msg), DOMException);
  });
});

Deno.test("both calls to Google carry the time limit", async () => {
  const sa = await fakeAccount();
  const limits = await withGoogle(null, async () => {
    assertEquals(await send(sa, "device", msg), "ok");
  });
  assertEquals(limits, [FCM_TIMEOUT_MS, FCM_TIMEOUT_MS]);
});

Deno.test("a hung message call ends with an error (the caller retries it later)", async () => {
  const sa = await fakeAccount();
  await withGoogle("message", async () => {
    await assertRejects(() => send(sa, "device", msg), DOMException);
  });
});
