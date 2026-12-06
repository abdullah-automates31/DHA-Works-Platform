/** Sidebar entries whose page sits under another entry's address (Cancellations is /jobs/cancellations): the outer entry must not light up there too. */
const OWN_ENTRY_UNDER: Record<string, string[]> = { '/jobs': ['/jobs/cancellations'] };

/** True when `href` is the sidebar entry for the page at `pathname`. */
export function navActive(pathname: string, href: string): boolean {
  if ((OWN_ENTRY_UNDER[href] ?? []).some((inner) => pathname === inner || pathname.startsWith(`${inner}/`))) return false;
  return pathname === href || pathname.startsWith(`${href}/`);
}
