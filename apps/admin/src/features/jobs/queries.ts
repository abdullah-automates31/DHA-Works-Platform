import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database } from '@dha/supabase';
import { PAGE_SIZE, type JobFilter, type JobStage } from '../../lib/format.ts';
import { safeJobPath } from '../../lib/json.ts';
import { missingOrThrow } from '../../lib/status.ts';
import { parsePersonName, type PersonFilter } from './filters.ts';
import { parseCancellations, parseJobCounts, parseJobDetail, parseJobMoney, parseJobSchedule, parseJobs, parseLiveJobs, type JobDetail, type JobMoney, type JobSchedule, type LiveJob } from './parse.ts';

type Client = SupabaseClient<Database>;

/** Null when the numbers did not load: the pills then have no number. */
export async function loadJobCounts(supabase: Client) {
  const { data, error } = await supabase.rpc('admin_jobs_counts');
  return error ? null : parseJobCounts(data);
}

export async function loadJobs(supabase: Client, o: { status: JobFilter | null; stage?: JobStage | null; phase: number | null; category: number | null; today: boolean; q: string; page: number; person?: PersonFilter; posted?: string | null }) {
  // Not an ID: there is no such person, so there is nothing to ask for.
  if (o.person?.kind === 'invalid') return { ok: true, list: parseJobs(null), personName: null };
  const { data, error } = await supabase.rpc('admin_jobs_list', {
    p_status: o.status ?? undefined, p_phase: o.phase ?? undefined, p_category: o.category ?? undefined, p_today: o.today,
    p_search: o.q || undefined, p_limit: PAGE_SIZE, p_offset: (o.page - 1) * PAGE_SIZE, p_stage: o.stage ?? undefined,
    p_person: o.person?.kind === 'id' ? o.person.id : undefined, p_posted: o.posted ?? undefined,
  });
  return { ok: !error, list: parseJobs(error ? null : data), personName: parsePersonName(error ? null : data) };
}

/** Null when there is no such job; throws when it could not be loaded. */
export async function loadJobDetail(supabase: Client, id: string): Promise<JobDetail | null> {
  const { data, error } = await supabase.rpc('admin_job_detail', { p_job: id });
  return error ? missingOrThrow(error) : parseJobDetail(data);
}

/** Every quote on the job, with the DHA fee, and the DHA due (migration 0102). Staff only; null if the call fails. */
export async function loadJobMoney(supabase: Client, id: string): Promise<JobMoney | null> {
  const { data, error } = await supabase.rpc('admin_job_money', { p_job: id });
  return error ? null : parseJobMoney(data);
}

/** The visit time history and the overdue state of a job (migration 0105). Staff only; null if the call fails. */
export async function loadJobSchedule(supabase: Client, id: string): Promise<JobSchedule | null> {
  const { data, error } = await supabase.rpc('admin_job_schedule', { p_job: id });
  return error ? null : parseJobSchedule(data);
}

/** The jobs that suspending this worker would flag (migration 0102). */
export async function loadWorkerLiveJobs(supabase: Client, workerId: string): Promise<LiveJob[] | null> {
  const { data, error } = await supabase.rpc('admin_worker_live_jobs', { p_worker: workerId });
  return error ? null : parseLiveJobs(data);
}

/** Five-minute links to the job photos and the voice note. */
export async function jobMediaUrls(supabase: Client, paths: string[]): Promise<Record<string, string>> {
  const ok = paths.filter(safeJobPath);
  if (ok.length === 0) return {};
  const { data } = await supabase.storage.from('job-media').createSignedUrls(ok, 300);
  const out: Record<string, string> = {};
  for (const row of data ?? []) if (row.path && row.signedUrl) out[row.path] = row.signedUrl;
  return out;
}

export async function loadCancellations(supabase: Client, status: 'pending' | 'all', pageNo: number) {
  const { data, error } = await supabase.rpc('admin_cancellations_list', { p_status: status, p_limit: PAGE_SIZE, p_offset: (pageNo - 1) * PAGE_SIZE });
  return { ok: !error, list: parseCancellations(error ? null : data) };
}

export async function loadFilterOptions(supabase: Client) {
  const [phases, categories] = await Promise.all([
    supabase.from('service_areas').select('phase').order('phase'),
    supabase.from('categories').select('id, name').order('sort'),
  ]);
  return {
    phases: (phases.data ?? []).map((p) => p.phase),
    categories: (categories.data ?? []).map((c) => ({ id: c.id, name: c.name })),
  };
}
