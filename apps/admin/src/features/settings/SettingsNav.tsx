import Link from 'next/link';
import type { ReactNode } from 'react';
import { LinkPending } from '@/components/LinkPending';
import { Icon } from '@/components/ui';
import type { SectionKey } from './rules';

export type NavItem = { key: SectionKey; label: string; icon: ReactNode };

/**
 * The list of settings sections on the left (a wrapped row of buttons on a phone). The search box was removed on
 * 30 Nov 2026 (owner): the list is short enough to scan, and every section is one click away.
 */
export function SettingsNav({ groups, danger, active }: { groups: { title: string; items: NavItem[] }[]; danger: NavItem; active: SectionKey }) {
  const link = (i: NavItem, extra = '') => (
    <Link key={i.key} href={`/settings?tab=${i.key}`} prefetch={false} className={`sitem${i.key === active ? ' on' : ''}${extra}`} aria-current={i.key === active ? 'page' : undefined}>
      <Icon>{i.icon}</Icon>
      {i.label}
      <LinkPending />
    </Link>
  );

  return (
    <nav className="snav" aria-label="Settings sections">
      {groups.map((g) => (
        <div key={g.title} className="sg">
          <div className="gt">{g.title}</div>
          {g.items.map((i) => link(i))}
        </div>
      ))}
      <div className="sg">{link(danger, ' danger')}</div>
    </nav>
  );
}
