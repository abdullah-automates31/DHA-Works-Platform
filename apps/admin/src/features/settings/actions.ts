'use server';

import { revalidatePath } from 'next/cache';
import { headers } from 'next/headers';
import { redirect } from 'next/navigation';
import { BAD_REQUEST, field, refusal, type ActionState } from '@/lib/action';
import { requireAdmin } from '@/lib/auth';
import { isUuid } from '@/lib/json';
import { createClient } from '@/lib/supabase/server';
import { categoryDeletedPath, checkInviteEmail, confirmedPath, checkNewPassword, checkSettings, inviteLink, parseExpected } from './rules';

function refresh() {
  revalidatePath('/settings');
}

export async function saveSettingsAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const v = {
    number: field(formData, 'helplineNumber', 20),
    customerEnabled: formData.get('helplineCustomerEnabled') === 'on',
    workerEnabled: formData.get('helplineWorkerEnabled') === 'on',
    reportDays: Number(field(formData, 'reportDays', 3)),
    reviewDays: Number(field(formData, 'reviewDays', 3)),
  };
  const ok = checkSettings(v);
  if (!ok.ok) return { error: ok.hint };
  const expected = parseExpected(field(formData, 'expected', 1000));
  if (!expected) return BAD_REQUEST;
  const { error } = await supabase.rpc('admin_save_settings', {
    p_helpline_number: v.number, p_helpline_customer_enabled: v.customerEnabled, p_helpline_worker_enabled: v.workerEnabled,
    p_report_window_days: v.reportDays, p_review_window_days: v.reviewDays, p_expected: expected,
  });
  if (error) return refusal(error)!;
  refresh();
  return { ok: 'Settings saved.' };
}

export async function setCategoryAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const id = Number(field(formData, 'categoryId', 6));
  const active = formData.get('active') === '1';
  const name = field(formData, 'name', 40);
  const subtitle = field(formData, 'subtitle', 80);
  const expected = parseExpected(field(formData, 'expected', 1000));
  if (!Number.isInteger(id) || id < 1 || !expected) return BAD_REQUEST;
  const { error } = await supabase.rpc('admin_update_category', { p_id: id, p_name: name, p_subtitle: subtitle, p_active: active, p_expected: expected });
  if (error) return refusal(error)!;
  refresh();
  return { ok: 'Saved.' };
}

/** Delete a category nothing uses (migration 0082). The database refuses one with jobs or workers, and the last one that is on. */
export async function deleteCategoryAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const id = Number(field(formData, 'categoryId', 6));
  const name = field(formData, 'name', 40);
  if (!Number.isInteger(id) || id < 1) return BAD_REQUEST;
  const { error } = await supabase.rpc('admin_delete_category', { p_id: id });
  if (error) return refusal(error)!;
  refresh();
  // The row (and the dialog that sent this) is gone after the delete, so the message goes on the list page itself.
  redirect(categoryDeletedPath(name || 'The category'));
}

export async function addCategoryAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const name = field(formData, 'name', 40);
  const subtitle = field(formData, 'subtitle', 80);
  if (name.length < 2) return { error: 'The category name must be 2 to 40 characters.' };
  const { error } = await supabase.rpc('admin_add_category', { p_name: name, p_subtitle: subtitle });
  if (error) return refusal(error)!;
  refresh();
  return { ok: `${name} is added. Workers and residents see it in the apps.` };
}

export async function setPhaseAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const phase = Number(field(formData, 'phase', 2));
  const active = formData.get('active') === '1';
  if (!Number.isInteger(phase) || phase < 1 || phase > 8) return BAD_REQUEST;
  const { error } = await supabase.rpc('admin_set_phase_active', { p_phase: phase, p_active: active });
  if (error) return refusal(error)!;
  refresh();
  return { ok: 'Saved.' };
}

export async function inviteStaffAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const email = field(formData, 'email', 254).toLowerCase();
  const ok = checkInviteEmail(email);
  if (!ok.ok) return { error: ok.hint };
  const { data, error } = await supabase.rpc('invite_staff', { p_email: email });
  if (error) return refusal(error)!;
  const h = await headers();
  const host = h.get('x-forwarded-host') ?? h.get('host') ?? 'localhost:3000';
  const proto = h.get('x-forwarded-proto') ?? (host.startsWith('localhost') || host.startsWith('127.') ? 'http' : 'https');
  refresh();
  // The token is shown once, to the inviter, and only its hash is stored. It expires with the invite.
  return { ok: `Invite created. Send this link to ${email} (it is shown only now and works once): ${inviteLink(`${proto}://${host}`, email, String(data))}` };
}

export async function revokeInviteAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const id = formData.get('inviteId');
  if (!isUuid(id)) return BAD_REQUEST;
  const { error } = await supabase.rpc('revoke_staff_invite', { p_invite: id });
  if (error) return refusal(error)!;
  refresh();
  redirect(confirmedPath('invite_cancelled'));
}

export async function removeStaffAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const id = formData.get('profileId');
  const reason = field(formData, 'reason', 500);
  if (!isUuid(id)) return BAD_REQUEST;
  if (reason.length < 3) return { error: 'Write a reason (at least 3 characters).' };
  const { error } = await supabase.rpc('admin_remove_staff', { p_profile: id, p_reason: reason });
  if (error) return refusal(error)!;
  refresh();
  redirect(confirmedPath('staff_removed'));
}

/**
 * The invited person creates their own account here (nobody else ever sees the password), then the database turns it
 * into an admin account if, and only if, the email and the one-time token match a pending invite. Every failure
 * shows the same sentence so this page cannot be used to learn which emails were invited.
 */
export async function acceptInviteAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const email = field(formData, 'email', 254).toLowerCase();
  const token = field(formData, 'token', 200);
  const name = field(formData, 'name', 100);
  const password = typeof formData.get('password') === 'string' ? (formData.get('password') as string) : '';
  const confirm = typeof formData.get('confirm') === 'string' ? (formData.get('confirm') as string) : '';
  const generic: ActionState = { error: 'This invitation is not valid, or has expired. Ask the person who invited you for a new one.' };
  if (!checkInviteEmail(email).ok || token.length < 20 || name.length < 2) return generic;
  const pw = checkNewPassword(password, confirm);
  if (!pw.ok) return { error: pw.hint };

  const supabase = await createClient();
  // Check the invitation first, so a stranger cannot create accounts by calling this public page.
  const valid = await supabase.rpc('check_staff_invite', { p_email: email, p_token: token });
  if (valid.error || valid.data !== true) return generic;
  const { data, error } = await supabase.auth.signUp({ email, password });
  if (error || !data.session) {
    return { error: 'The account could not be created here. If you already have an account with this email, sign in is not enough: ask for help from the person who invited you.' };
  }
  const accepted = await supabase.rpc('accept_staff_invite', { p_email: email, p_token: token, p_full_name: name });
  if (accepted.error) {
    await supabase.auth.signOut();
    return generic;
  }
  await supabase.auth.signOut();
  redirect('/signin?e=invited');
}

/**
 * Saves one section of rules (jobs, workers or dues). The page only forwards the numbers: the database checks every value,
 * keeps the audit row with the old and new values, and refuses anything out of range with a plain sentence.
 */
export async function saveRulesAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const group = field(formData, 'group', 10);
  if (group !== 'jobs' && group !== 'workers' && group !== 'dues') return BAD_REQUEST;
  const expected = parseExpected(field(formData, 'expected', 1000));
  if (!expected) return BAD_REQUEST;
  const values: Record<string, number> = {};
  for (const [name, raw] of formData.entries()) {
    if (name === 'group' || name === 'expected' || name.startsWith('$ACTION')) continue;
    if (!/^[a-z_]{3,40}$/.test(name) || typeof raw !== 'string' || !/^[0-9]{1,6}(\.[0-9]{1,3})?$/.test(raw.trim())) return { error: 'Every setting needs a number. Check the boxes and try again.' };
    if (Object.keys(values).length >= 12) return BAD_REQUEST;
    values[name] = Number(raw.trim());
  }
  const { data, error } = await supabase.rpc('admin_rules_save', { p_group: group, p_values: values, p_expected: expected });
  if (error) return refusal(error)!;
  refresh();
  const changed = typeof data === 'object' && data !== null && 'changed' in data ? Number((data as { changed: unknown }).changed) : 0;
  return { ok: changed === 0 ? 'Nothing changed.' : `Saved. ${changed} ${changed === 1 ? 'setting' : 'settings'} changed.` };
}

/** Ends every other admin session (this one stays). The database wants the words SIGN OUT and writes the audit row. */
export async function signOutOthersAction(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const { supabase } = await requireAdmin();
  const { data, error } = await supabase.rpc('admin_signout_other_admins', { p_confirm: field(formData, 'confirm', 20) });
  if (error) return refusal(error)!;
  refresh();
  const ended = typeof data === 'object' && data !== null && 'ended' in data ? Number((data as { ended: unknown }).ended) : 0;
  return { ok: ended === 0 ? 'No other admin was signed in.' : `${ended} other ${ended === 1 ? 'session was' : 'sessions were'} signed out. This one stays.` };
}
