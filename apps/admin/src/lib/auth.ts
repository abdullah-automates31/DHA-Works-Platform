import 'server-only'; // the guards (requireAdmin, requireSession) can only run on the server
import { cache } from 'react';
import { redirect } from 'next/navigation';
import { CODE_PAGE_AUTO_SEND } from './codeRequest.ts';
import { parseStatus, statusFailure } from './status.ts';
import { createClient } from './supabase/server.ts';

/**
 * The signed-in session, checked without any network call: getClaims verifies the token signature locally (the project
 * signs with an asymmetric key). This is the building block under requireAdmin(); portal pages, views and actions all
 * use requireAdmin() themselves so a navigation that skips the layout still gets the database check.
 */
export const requireSession = cache(async function requireSession() {
  const supabase = await createClient();
  const { data } = await supabase.auth.getClaims();
  const sub = data?.claims?.sub;
  if (!sub) redirect('/signin');
  return { supabase, user: { id: sub, email: typeof data?.claims?.email === 'string' ? data.claims.email : null } };
});

/**
 * The full check, used by every portal page, view and action. A password alone is not enough: the database must report this
 * very session as verified (migration 0037). Anything unexpected is treated as "not an admin". The database rules
 * (is_admin) are the real gate; this is the first, friendly one. A revoked or suspended session is caught here.
 */
export const requireAdmin = cache(async function requireAdmin() {
  const session = await requireSession();
  const { data: status, error } = await session.supabase.rpc('admin_session_status');
  // The check itself failed (database or network trouble): show "try again", not "that account cannot use the portal".
  const failure = statusFailure(error);
  if (failure === 'signin') redirect('/signin');
  if (failure === 'unavailable') throw new Error('The session check could not be completed');
  const s = parseStatus(status);
  if (s === 'not_admin') redirect('/signin?e=notadmin');
  // The session's emailed code has expired (2-day rule): the code page emails a new one by itself.
  if (s === 'needs_code') redirect(CODE_PAGE_AUTO_SEND);
  return session;
});
