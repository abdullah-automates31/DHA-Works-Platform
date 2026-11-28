import { useEffect, useState } from 'react';

import { supabase } from '@/lib/supabase';

/** The settings the worker app reads. The worker app has its own switch since migration 0082; helpline_enabled is the customer app's. */
export const HELPLINE_ENABLED_KEY = 'helpline_worker_enabled';
export const HELPLINE_NUMBER_KEY = 'helpline_number';

/**
 * The DHA helpline number, or null while DHA has not approved showing it in THIS app (app_settings.helpline_worker_enabled
 * is false and the number empty by default, docs/DECISIONS.md). The settings are readable by signed-in users.
 */
export function useHelpline(): string | null {
  const [number, setNumber] = useState<string | null>(null);
  useEffect(() => {
    let active = true;
    void supabase
      .from('app_settings')
      .select('key, value')
      .in('key', [HELPLINE_ENABLED_KEY, HELPLINE_NUMBER_KEY])
      .then(({ data, error }) => {
        if (!active || error || !data) return;
        const enabled = data.find((r) => r.key === HELPLINE_ENABLED_KEY)?.value === true;
        const value = data.find((r) => r.key === HELPLINE_NUMBER_KEY)?.value;
        setNumber(enabled && typeof value === 'string' && value.trim() !== '' ? value.trim() : null);
      });
    return () => {
      active = false;
    };
  }, []);
  return number;
}
