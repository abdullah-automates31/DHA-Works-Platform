// storage-cleanup: deletes stored files nothing points at, through the Storage API (SQL alone would leave the bytes behind).
//
// Called by the database (private.storage_cleanup_kick, cron dw-storage-cleanup) with the shared x-cleanup-secret header, checked against
// Vault storage_cleanup_secret. The database decides everything: with app_settings.storage_orphan_cleanup_enabled off it hands out no file.
// Logs counts and bucket names only, never a file path. SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
import { createClient } from "@supabase/supabase-js";
import { cleanup } from "./cleanup.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const secret = req.headers.get("x-cleanup-secret") ?? "";
  const { data: ok } = secret ? await db.rpc("storage_cleanup_secret_matches", { p_secret: secret }) : { data: false };
  if (ok !== true) return json({ error: "unauthorized" }, 401);

  try {
    const result = await cleanup({
      claim: async () => {
        const { data, error } = await db.rpc("storage_cleanup_claim", { p_limit: 50 });
        if (error) throw new Error(`claim failed: ${error.message}`);
        return data ?? [];
      },
      remove: async (bucket, names) => (await db.storage.from(bucket).remove(names)).error?.message ?? null,
      settle: async () => {
        const { data, error } = await db.rpc("storage_cleanup_settle");
        if (error) throw new Error(`settle failed: ${error.message}`);
        return data;
      },
    });
    console.log("storage-cleanup", JSON.stringify(result));
    return json(result, result.errors.length ? 500 : 200);
  } catch (e) {
    const message = e instanceof Error ? e.message : "failed";
    console.error("storage-cleanup", message);
    return json({ error: message }, 500);
  }
});
