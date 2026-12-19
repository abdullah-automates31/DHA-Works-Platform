// Entry point: wires the handler to Supabase (service role, server-side only). Secrets (set with `supabase secrets set`, never committed):
// TURNSTILE_SECRET_KEY (the same Cloudflare Turnstile secret admin-password-reset uses). SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are injected by Supabase.
// NOT DEPLOYED anywhere yet (plan: docs/ADMIN-SIGNIN-TICKET-PLAN.md).
import { createClient } from "@supabase/supabase-js";
import { handle, type IssueResult, verifyTurnstile } from "./handler.ts";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

Deno.serve((req) =>
  handle(req, {
    verifyHuman: (token) =>
      verifyTurnstile({ fetch, secret: Deno.env.get("TURNSTILE_SECRET_KEY"), supabaseUrl: Deno.env.get("SUPABASE_URL") }, token),
    async issue(email): Promise<IssueResult> {
      const { data, error } = await db.rpc("admin_signin_ticket_issue", { p_email: email });
      if (error || (data !== "ok" && data !== "limit" && data !== "bad")) throw new Error("issue failed");
      return data;
    },
  })
);
