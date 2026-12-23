'use client';

import Link from 'next/link';
import { usePathname, useSearchParams } from 'next/navigation';
import { useEffect, useRef, useState } from 'react';
import { signOutAction } from '@/app/signin/actions';
import { navCountsAction } from '@/features/nav/actions';
import { badgeText, EMPTY_COUNTS, type NavCounts } from '@/features/nav/counts';
import { initials } from '@/features/verification/rules';
import { navActive } from '@/lib/navActive';
import { LinkPending } from './LinkPending';
import { SearchPalette } from './SearchPalette';
import { Avatar, Icon, ICONS } from './ui';

type Item = { href: string; label: string; icon: keyof typeof ICONS; badge?: number; red?: boolean };

// The badges come from one call (admin_nav_counts, migration 0120). The layout stays mounted between pages, so the sidebar
// asks again after every page change, after any form is sent (an admin action) and when the tab comes back into view.
// No timer polls in the background.
// `null`: the numbers did not load. Numbers that are already shown stay; without any, the sidebar says so and asks once more.
function useNavCounts(initial: NavCounts | null): NavCounts | null {
  const [counts, setCounts] = useState(initial);
  const pathname = usePathname();
  const search = useSearchParams().toString();
  const first = useRef(true);
  const busy = useRef(false);
  const refresh = useRef(async () => {
    if (busy.current) return;
    busy.current = true;
    try {
      const next = await navCountsAction();
      if (next) setCounts(next);
    } catch {
      /* keep what is shown */
    } finally {
      busy.current = false;
    }
  });

  // a new render of the layout brings fresh numbers too
  const [seen, setSeen] = useState(initial);
  if (seen !== initial) {
    setSeen(initial);
    if (initial) setCounts(initial);
  }

  useEffect(() => {
    if (first.current) {
      first.current = false;
      if (!initial) void refresh.current();
      return;
    }
    void refresh.current();
    // eslint-disable-next-line react-hooks/exhaustive-deps -- `initial` only matters on the first run
  }, [pathname, search]);

  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    const onSubmit = () => {
      clearTimeout(timer);
      timer = setTimeout(() => void refresh.current(), 1500);
    };
    const onVisible = () => {
      if (document.visibilityState === 'visible') void refresh.current();
    };
    document.addEventListener('submit', onSubmit, true);
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      clearTimeout(timer);
      document.removeEventListener('submit', onSubmit, true);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, []);

  return counts;
}

export function Sidebar({ initial }: { initial: NavCounts | null }) {
  const counts = useNavCounts(initial);
  const { name, workers, residents, reports, unsafeOpen, requests, dues, cancellations } = counts ?? EMPTY_COUNTS;
  const pathname = usePathname();
  const isActive = (href: string) => navActive(pathname, href);
  const groups: { title?: string; items: Item[] }[] = [
    { items: [{ href: '/dashboard', label: 'Dashboard', icon: 'dashboard' }, { href: '/analytics', label: 'Analytics', icon: 'chart' }] },
    {
      title: 'Verification',
      items: [
        { href: '/workers', label: 'Workers', icon: 'workers', badge: workers },
        { href: '/residents', label: 'Residents', icon: 'residents', badge: residents },
      ],
    },
    {
      title: 'Operations',
      items: [
        { href: '/jobs', label: 'Jobs', icon: 'jobs' },
        { href: '/jobs/cancellations', label: 'Cancellations', icon: 'cancel', badge: cancellations },
        { href: '/reports', label: 'Reports', icon: 'reports', badge: reports, red: unsafeOpen > 0 },
        { href: '/helpline', label: 'Helpline log', icon: 'helpline' },
        { href: '/requests', label: 'Worker requests', icon: 'users', badge: requests },
        { href: '/dues', label: 'Dues', icon: 'jobs', badge: dues },
        { href: '/reviews', label: 'Reviews', icon: 'reviews' },
      ],
    },
    {
      title: 'Manage',
      items: [
        { href: '/users', label: 'Users', icon: 'users' },
        { href: '/settings', label: 'Settings', icon: 'settings' },
      ],
    },
  ];

  return (
    <aside className="nav">
      <div className="brand">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img className="crest" src="/dha-crest.png" alt="DHA Karachi" />
        <div>
          <b>DHA Works</b>
          <span>Admin portal</span>
        </div>
      </div>
      <SearchPalette />
      <nav aria-label="Main menu" className="navlist">
      {counts ? null : <div className="sep" role="status">Waiting numbers not loaded</div>}
      {groups.map((g, i) => (
        <div key={g.title ?? i} style={{ display: 'contents' }}>
          {g.title ? <div className="sep">{g.title}</div> : null}
          {g.items.map((it) => (
            <Link key={it.href} className={`ni${isActive(it.href) ? ' on' : ''}`} href={it.href} prefetch={false} aria-current={isActive(it.href) ? 'page' : undefined}>
              <Icon>{ICONS[it.icon]}</Icon>
              {it.label}
              {badgeText(it.badge) ? (
                <span className={`n${it.red ? ' r' : ''}`} aria-label={`${it.badge} waiting${it.red ? ', including unsafe reports' : ''}`}>{badgeText(it.badge)}</span>
              ) : null}
              <LinkPending />
            </Link>
          ))}
        </div>
      ))}
      </nav>
      <div className="me">
        <Avatar initials={initials(name)} seed={name ?? 'staff'} />
        <div>
          <b>{name ?? 'Staff member'}</b>
          <span>DHA staff</span>
        </div>
        <form action={signOutAction} style={{ marginLeft: 'auto' }}>
          <button type="submit" style={{ background: 'none', border: 0, padding: 0, cursor: 'pointer', color: '#B2C4DA', fontWeight: 700, fontSize: 12, fontFamily: 'inherit' }}>
            Sign out
          </button>
        </form>
      </div>
    </aside>
  );
}
