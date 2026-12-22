// The ids of a request end up in the web address of every database call (`id=in.(...)`), about 37 characters each. A job that matches hundreds of
// workers, or a retry of 500 rows, made an address longer than the gateway accepts, so nobody got the push. Small batches keep it short.
export const BATCH = 100;

export interface Summary {
  claimed: number;
  sent: number;
  failed: number;
  skipped: number;
  removedTokens: number;
  retried: number;
}

export const nothing = (): Summary => ({ claimed: 0, sent: 0, failed: 0, skipped: 0, removedTokens: 0, retried: 0 });

/** Runs every batch, also when one of them fails: the others are still delivered. `errors` holds the message of each batch that failed. */
export async function inBatches(ids: string[], run: (batch: string[]) => Promise<Summary>, size = BATCH): Promise<{ total: Summary; errors: string[] }> {
  const batches: string[][] = [];
  for (let i = 0; i < ids.length; i += size) batches.push(ids.slice(i, i + size));
  const total = nothing();
  const errors: string[] = [];
  for (const r of await Promise.allSettled(batches.map((b) => run(b)))) {
    if (r.status === "rejected") {
      errors.push(r.reason instanceof Error ? r.reason.message : "batch failed");
      continue;
    }
    for (const k of Object.keys(total) as (keyof Summary)[]) total[k] += r.value[k];
  }
  return { total, errors };
}
