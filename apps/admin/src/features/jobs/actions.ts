'use server';

import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { BAD_REQUEST, field, refusal, type ActionState } from '@/lib/action';
import { requireAdmin } from '@/lib/auth';
import { buildHref } from '@/lib/format';
import { isUuid } from '@/lib/json';
import { safeJobCode } from './cancellationRules';

function refresh(jobId: string | null) {
  if (jobId) revalidatePath(`/jobs/${jobId}`);
  revalidatePath('/jobs');
  revalidatePath('/jobs/cancellations');
  revalidatePath('/dashboard');
}

function needReason(reason: string): ActionState | null {
  return reason.length < 3 ? { error: 'Write a reason (at least 3 characters).' } : null;
}

export async function cancelJobAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const jobId = formData.get('jobId');
  const reason = field(formData, 'reason', 500);
  if (!isUuid(jobId)) return BAD_REQUEST;
  const bad = needReason(reason);
  if (bad) return bad;
  const { error } = await supabase.rpc('admin_cancel_job', { p_job: jobId, p_reason: reason });
  if (error) return (await refusal(error))!;
  refresh(jobId);
  return { ok: 'The job is cancelled and both people have been told.' };
}

export async function resumeJobAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const jobId = formData.get('jobId');
  const note = field(formData, 'note', 500);
  if (!isUuid(jobId)) return BAD_REQUEST;
  const bad = needReason(note);
  if (bad) return bad;
  const { error } = await supabase.rpc('admin_job_resume', { p_job: jobId, p_note: note });
  if (error) return (await refusal(error))!;
  refresh(jobId);
  return { ok: 'The job is no longer under review.' };
}

export async function replaceWorkerAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const jobId = formData.get('jobId');
  const reason = field(formData, 'reason', 500);
  if (!isUuid(jobId)) return BAD_REQUEST;
  const bad = needReason(reason);
  if (bad) return bad;
  const { error } = await supabase.rpc('admin_job_replace_worker', { p_job: jobId, p_reason: reason });
  if (error) return (await refusal(error))!;
  refresh(jobId);
  return { ok: 'The worker is replaced. The job is open again for other workers.' };
}

export async function decideCancellationAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const requestId = formData.get('requestId');
  const jobId = formData.get('jobId');
  const decision = formData.get('decision');
  const note = field(formData, 'note', 500);
  if (!isUuid(requestId) || (decision !== 'approve' && decision !== 'decline')) return BAD_REQUEST;
  // A reason is needed for both decisions (owner, 16 Dec).
  if (needReason(note)) {
    return { error: decision === 'decline' ? 'Write the reason the job carries on (at least 3 characters). The requester sees it.' : 'Write the reason for cancelling (at least 3 characters).' };
  }
  const { error } = await supabase.rpc('admin_decide_cancellation', { p_request: requestId, p_approve: decision === 'approve', p_note: note });
  if (error) return (await refusal(error))!;
  refresh(isUuid(jobId) ? jobId : null);
  // The request leaves the Waiting list (and its form with it), so a message inside the form would vanish with it: go to the page and show the
  // confirmation there. From the list the staff member lands back on the list; from the job page, on the job.
  const done = decision === 'approve' ? 'approved' : 'declined';
  const back = formData.get('back');
  if (back === 'list') redirect(buildHref('/jobs/cancellations', { done, job: safeJobCode(formData.get('jobCode')), show: formData.get('show') === 'all' ? 'all' : null }));
  if (back === 'job' && isUuid(jobId)) redirect(buildHref(`/jobs/${jobId}`, { done }));
  return { ok: decision === 'approve' ? 'Approved. The job is cancelled and both people have been told.' : 'Declined. The requester has been told why.' };
}
