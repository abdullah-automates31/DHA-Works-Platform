'use client';

import { useRouter } from 'next/navigation';

// "Go Back" on the not-found page. It steps back in the browser history; when there is nothing to go back to
// (the person opened the bad address directly), it goes to the dashboard instead.
export function GoBackButton({ className, fallbackHref, children }: { className?: string; fallbackHref: string; children: React.ReactNode }) {
  const router = useRouter();
  return (
    <button
      type="button"
      className={className}
      onClick={() => {
        if (window.history.length > 1) router.back();
        else router.push(fallbackHref);
      }}
    >
      {children}
    </button>
  );
}
