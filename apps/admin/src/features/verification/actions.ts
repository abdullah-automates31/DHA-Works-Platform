'use server';

import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { BAD_REQUEST, field, refusal, type ActionState } from '@/lib/action';
import { requireAdmin } from '@/lib/auth';
import { isUuid } from './parse';
import { canSubmit, isDecision, isDocType, isDocVerdict, karachiInputToIso, normaliseChecks, REASON_MAX, REASON_MIN, VISIT_OUTCOMES, type Role } from './rules';

export type DecideState = { error?: string };

/**
 * Sends one verification decision. The form is checked again here (never trust the browser), then the database
 * function applies its own rules: verified admin session, status, checklist, reason, audit and notification.
 */
export async function decideAction(_prev: DecideState, formData: FormData): Promise<DecideState> {
  const { supabase } = await requireAdmin();

  const profileId = formData.get('profileId');
  const role = formData.get('role');
  const decision = formData.get('decision');
  const reason = typeof formData.get('reason') === 'string' ? (formData.get('reason') as string) : '';
  if (!isUuid(profileId) || (role !== 'worker' && role !== 'resident') || !isDecision(role as Role, decision)) {
    return { error: 'That request was not understood. Reload the page and try again.' };
  }

  let parsed: unknown = null;
  try {
    parsed = JSON.parse(typeof formData.get('checks') === 'string' ? (formData.get('checks') as string) : '{}');
  } catch {
    parsed = null;
  }
  const checks = normaliseChecks(role, parsed);
  const ok = canSubmit(role, decision, checks, reason);
  if (!ok.ok) return { error: ok.hint };

  const { error } = await supabase.rpc('admin_decide_verification', {
    p_profile: profileId,
    p_decision: decision,
    p_reason: reason.trim(),
    p_checklist: checks,
  });
  // A decision needs a code typed in the last 15 minutes (migration 0049): that sends the person to /confirm and back.
  // Every other refusal comes back as a plain sentence.
  if (error) return (await refusal(error))!;
  // The sidebar counts live in the layout, so refresh it too (otherwise the badge keeps the old number).
  revalidatePath('/', 'layout');
  redirect(`/${role}s?done=${decision}`);
}

/**
 * Lets a rejected applicant apply again (migration 0054): the application goes back to "needs changes" with the reason
 * staff wrote. The database checks the verified session (the code is asked at sign-in only, migration 0060), the status and the reason.
 */
export async function reopenAction(_prev: DecideState, formData: FormData): Promise<DecideState> {
  const { supabase } = await requireAdmin();

  const profileId = formData.get('profileId');
  const role = formData.get('role');
  const reason = typeof formData.get('reason') === 'string' ? (formData.get('reason') as string).trim() : '';
  if (!isUuid(profileId) || (role !== 'worker' && role !== 'resident')) {
    return { error: 'That request was not understood. Reload the page and try again.' };
  }
  if (reason.length < REASON_MIN) return { error: 'Write a reason the applicant will see.' };
  if (reason.length > REASON_MAX) return { error: `The reason is too long (${REASON_MAX} characters at most).` };

  const { error } = await supabase.rpc('admin_reopen_rejected', { p_profile: profileId, p_reason: reason });
  // Needs a code typed in the last 15 minutes: that sends the person to /confirm and back.
  if (error) return (await refusal(error))!;
  revalidatePath('/', 'layout');
  redirect(`/${role}s?tab=rejected&done=reopened`);
}

// ---------------------------------------------------------------- 0113: document checks, notes, HQ visits
// Each one is checked here and again by the database (verified admin, application status, note length, audit row).
// They stay on the review page and refresh it, so staff see the result next to the document or visit.

function backTo(role: unknown, id: string) {
  revalidatePath(`/${role === 'resident' ? 'residents' : 'workers'}/${id}`);
  revalidatePath('/', 'layout');
}

export async function reviewDocumentAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const profileId = formData.get('profileId');
  const role = formData.get('role');
  const doc = formData.get('doc');
  const verdict = formData.get('verdict');
  const note = field(formData, 'note', 500);
  if (!isUuid(profileId) || !isDocType(doc) || !isDocVerdict(verdict)) return BAD_REQUEST;
  if (verdict !== 'verified' && note.length < REASON_MIN) return { error: 'Write what is wrong with this document.' };
  const { error } = await supabase.rpc('admin_verification_review_document', { p_profile: profileId, p_doc: doc, p_verdict: verdict, p_note: note });
  if (error) return (await refusal(error))!;
  backTo(role, profileId);
  return { ok: 'Saved.' };
}

export async function addNoteAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const profileId = formData.get('profileId');
  const role = formData.get('role');
  const body = field(formData, 'body', 1000);
  if (!isUuid(profileId)) return BAD_REQUEST;
  if (body.length < REASON_MIN) return { error: 'Write a note.' };
  const { error } = await supabase.rpc('admin_verification_add_note', { p_profile: profileId, p_body: body });
  if (error) return (await refusal(error))!;
  backTo(role, profileId);
  return { ok: 'Note saved. Only staff can see it.' };
}

export async function scheduleVisitAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const profileId = formData.get('profileId');
  const role = formData.get('role');
  const when = karachiInputToIso(formData.get('when'));
  const note = field(formData, 'note', 500);
  if (!isUuid(profileId)) return BAD_REQUEST;
  if (!when) return { error: 'Choose the day and time of the visit.' };
  const { error } = await supabase.rpc('admin_hq_visit_schedule', { p_profile: profileId, p_when: when, p_note: note });
  if (error) return (await refusal(error))!;
  backTo(role, profileId);
  return { ok: 'Visit saved. Call the applicant to tell them the time.' };
}

export async function recordVisitAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const profileId = formData.get('profileId');
  const role = formData.get('role');
  const outcome = formData.get('outcome');
  const note = field(formData, 'note', 1000);
  if (!isUuid(profileId) || !VISIT_OUTCOMES.some((o) => o.value === outcome)) return BAD_REQUEST;
  if (note.length < REASON_MIN) return { error: 'Write what happened at the visit.' };
  const { error } = await supabase.rpc('admin_hq_visit_record', { p_profile: profileId, p_outcome: outcome as string, p_note: note });
  if (error) return (await refusal(error))!;
  backTo(role, profileId);
  return { ok: 'Visit recorded. You can now approve or reject.' };
}

/**
 * Sends an APPROVED worker back to Visit HQ when a genuine issue is found (0115). The database refuses while the
 * worker has a scheduled or in-progress job or a quote waiting for a customer (owner decision, 9 Dec 2026).
 */
export async function reopenApprovedAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const profileId = formData.get('profileId');
  const reason = field(formData, 'reason', REASON_MAX);
  if (!isUuid(profileId)) return BAD_REQUEST;
  if (reason.length < REASON_MIN) return { error: 'Write a reason the worker will see.' };
  const { error } = await supabase.rpc('admin_reopen_approved', { p_profile: profileId, p_reason: reason });
  if (error) return (await refusal(error))!;
  revalidatePath('/', 'layout');
  redirect('/workers?tab=visit_hq&done=visit_hq');
}
