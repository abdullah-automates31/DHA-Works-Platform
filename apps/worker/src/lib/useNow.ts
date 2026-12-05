import { useEffect, useState } from 'react';

/**
 * The current time, refreshed every minute (or every `ms`) while the screen is open. Overdue status and "Overdue by 5 hours" are worked out
 * from it, so a screen that stays open keeps them right instead of showing the time it was loaded at.
 */
export function useNow(ms = 60_000): Date {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), ms);
    return () => clearInterval(id);
  }, [ms]);
  return now;
}
