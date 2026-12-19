// Admin sign-in ticket (migration 0129, docs/ADMIN-SIGNIN-TICKET-PLAN.md). Public entrance: the person is not signed in, so the gateway
// JWT check is OFF (verify_jwt = false) and this handler does its own checks.
//
// What it does: checks the Cloudflare Turnstile token ITSELF (so calling Supabase directly cannot skip it) and, only if Cloudflare says the
// visitor passed, asks the database for a one-time sign-in ticket for the e-mail address (valid 60 seconds, single use). The database hook
// public.custom_access_token_hook then refuses an admin PASSWORD sign-in that has no live ticket.
//
// Security model:
//  * The answer is the same for any address: it never says whether the address belongs to an admin.
//  * The ticket is not returned. It is bound to the address, so the caller gets nothing it could hand to someone else.
//  * 20 tickets an hour per address (database), and each one costs a solved Turnstile.
//  * Nothing is logged here: no address, no token.
//  * It does not sign anyone in and never sees a password.

export type IssueResult = "ok" | "limit" | "bad";

export interface Deps {
  verifyHuman(token: string): Promise<boolean>;
  issue(email: string): Promise<IssueResult>;
}

const MAX_BODY_BYTES = 4096;
const EMAIL = /^[^@\s<>"]+@[^@\s<>"]+\.[^@\s<>"]+$/;

const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

export function cleanEmail(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const e = v.trim().toLowerCase();
  return e.length <= 254 && EMAIL.test(e) ? e : null;
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method !== "POST") return json(405, { error: "method not allowed" });
  const raw = await req.text();
  if (raw.length > MAX_BODY_BYTES) return json(413, { error: "body too large" });
  let body: Record<string, unknown>;
  try {
    const parsed = JSON.parse(raw);
    if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("not an object");
    body = parsed as Record<string, unknown>;
  } catch {
    return json(400, { error: "bad request" });
  }

  const email = cleanEmail(body.email);
  if (!email) return json(400, { error: "bad request" });

  // An empty token is passed on: the checker refuses it when Turnstile is on and accepts it only on a local project without a secret.
  const token = body.turnstile;
  if (typeof token !== "string" || token.length > 2048) return json(403, { error: "security check failed" });
  const human = await deps.verifyHuman(token).catch(() => false);
  if (!human) return json(403, { error: "security check failed" });

  const issued = await deps.issue(email).catch((): null => null);
  if (issued === "ok") return json(200, { status: "ok" });
  if (issued === "limit") return json(429, { status: "limit" });
  if (issued === "bad") return json(400, { error: "bad request" });
  return json(500, { error: "internal error" });
}

/** Local development only: skip the Turnstile check when no secret is set AND the project URL is local. */
export function turnstileSkipAllowed(secret: string | undefined, supabaseUrl: string | undefined): boolean {
  if (secret) return false;
  if (!supabaseUrl) return false;
  try {
    const host = new URL(supabaseUrl).hostname;
    return host === "localhost" || host === "127.0.0.1" || host === "kong" || host === "host.docker.internal" || host.endsWith(".internal");
  } catch {
    return false;
  }
}

export const SITEVERIFY_URL = "https://challenges.cloudflare.com/turnstile/v0/siteverify";

/** Anything that is not an explicit success from Cloudflare counts as a failure. */
export async function verifyTurnstile(
  deps: { fetch: typeof fetch; secret: string | undefined; supabaseUrl: string | undefined },
  token: string,
): Promise<boolean> {
  if (turnstileSkipAllowed(deps.secret, deps.supabaseUrl)) return true;
  if (!deps.secret || token.length === 0) return false; // hosted project without a secret, or no token: closed
  const res = await deps.fetch(SITEVERIFY_URL, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ secret: deps.secret, response: token }),
    signal: AbortSignal.timeout(8_000),
  });
  if (!res.ok) return false;
  const j = await res.json().catch(() => null);
  return j !== null && typeof j === "object" && (j as { success?: unknown }).success === true;
}
