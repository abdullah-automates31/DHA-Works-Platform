// The steps of one cleanup run, without any network, so they can be tested. The database chooses the files and keeps the record.
export interface ClaimedFile {
  bucket_id: string;
  name: string;
}
export interface Deps {
  /** At most 50 files; empty while the switch is off. */
  claim(): Promise<ClaimedFile[]>;
  /** Deletes through the Storage API (row and bytes). Returns an error text or null. */
  remove(bucket: string, names: string[]): Promise<string | null>;
  /** The database checks which files are really gone and writes the audit rows. */
  settle(): Promise<{ deleted: number; not_deleted: number }>;
}
export interface Result {
  claimed: number;
  deleted: number;
  not_deleted: number;
  errors: string[];
}

// The database never hands out another bucket; this is a second lock on the evidence buckets (identity, report-media).
const ALLOWED = new Set(["job-media", "dues-proof", "worker-media"]);
const MAX_FILES = 50;

export async function cleanup(deps: Deps): Promise<Result> {
  const files = await deps.claim();
  const errors: string[] = [];
  const groups = new Map<string, string[]>();
  if (files.length > MAX_FILES) errors.push(`more than ${MAX_FILES} files claimed: nothing deleted`);
  else {
    for (const f of files) {
      if (!ALLOWED.has(f.bucket_id)) errors.push(`bucket not allowed: ${f.bucket_id}`);
      else groups.set(f.bucket_id, [...(groups.get(f.bucket_id) ?? []), f.name]);
    }
  }
  for (const [bucket, names] of groups) {
    const error = await deps.remove(bucket, names).catch((e) => String(e?.message ?? e));
    if (error) errors.push(`${bucket}: ${error}`);
  }
  // Always settle what was claimed, also after an error: some files may be gone and must be in the audit log.
  const done = files.length ? await deps.settle() : { deleted: 0, not_deleted: 0 };
  return { claimed: files.length, deleted: done.deleted, not_deleted: done.not_deleted, errors };
}
