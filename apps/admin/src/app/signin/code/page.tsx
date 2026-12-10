import { redirect } from 'next/navigation';
import { SignInShell } from '@/components/SignInShell';
import { requestAdminCode } from '@/lib/adminCode';
import { afterAutoSend, AUTO_SEND_FLAG } from '@/lib/codeRequest';
import { parseStatus } from '@/lib/status';
import { createClient } from '@/lib/supabase/server';
import { CodeForm } from './CodeForm';

export default async function CodePage({ searchParams }: { searchParams: Promise<{ s?: string }> }) {
  const supabase = await createClient();
  const { data } = await supabase.auth.getUser();
  if (!data.user) redirect('/signin');
  const { data: status } = await supabase.rpc('admin_session_status');
  const s = parseStatus(status);
  if (s === 'not_admin') redirect('/signin?e=notadmin');
  if (s === 'verified') redirect('/dashboard');
  const { s: flag } = await searchParams;
  // Reached because the session's code expired (not from the password step, which already emailed one): send a code
  // now, then reload without the flag so a refresh does not send another.
  if (flag === AUTO_SEND_FLAG) redirect(afterAutoSend(await requestAdminCode()));
  return (
    <SignInShell>
      <CodeForm notSent={flag === 'notsent'} />
    </SignInShell>
  );
}
