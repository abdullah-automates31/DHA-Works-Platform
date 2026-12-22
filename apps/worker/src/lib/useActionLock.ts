import { useCallback, useRef, useState } from 'react';

/**
 * One action at a time. `busy` is for the screen (spinner, disabled button) and arrives with the next render, which is too late
 * for two taps in the same moment; the ref is what stops the second one. `run` gives undefined when an action is already running,
 * and always unlocks, also when the action throws (the error goes to the caller).
 */
export function useActionLock() {
  const locked = useRef(false);
  const [busy, setBusy] = useState(false);
  const run = useCallback(async <T,>(action: () => Promise<T>): Promise<T | undefined> => {
    if (locked.current) return undefined;
    locked.current = true;
    setBusy(true);
    try {
      return await action();
    } finally {
      locked.current = false;
      setBusy(false);
    }
  }, []);
  return { busy, run };
}
