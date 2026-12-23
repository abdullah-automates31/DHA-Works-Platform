import { Suspense, type ReactNode } from 'react';
import { KeptNotice } from '@/components/KeptNotice';
import { Sidebar } from '@/components/Sidebar';
import { parseNavCounts } from '@/features/nav/counts';
import { requireAdmin } from '@/lib/auth';

/** The sidebar numbers load on their own so they never hold up the page: one call for every badge (migration 0120). */
async function SidebarWithCounts() {
  const { supabase } = await requireAdmin();
  const { data, error } = await supabase.rpc('admin_nav_counts');
  return <Sidebar initial={error ? null : parseNavCounts(data)} />;
}

export default async function PortalLayout({ children }: { children: ReactNode }) {
  // Redirects before anything is shown when the session is not a verified admin (the pages load their data meanwhile).
  await requireAdmin();
  return (
    <div className="app">
      <a className="skip" href="#main">Skip to content</a>
      <Suspense fallback={<aside className="nav" />}>
        <SidebarWithCounts />
      </Suspense>
      <main id="main" tabIndex={-1} className="main">{children}</main>
      <KeptNotice />
    </div>
  );
}
