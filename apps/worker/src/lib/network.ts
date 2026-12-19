// One NetInfo subscription for the whole app (features/network/rules.ts has the rules).
//   * useOffline(): true while the phone has no internet (after a short delay, so a brief drop does not flicker).
//   * onReconnect(cb): runs cb when the connection comes back; returns the unsubscribe function.
//   * useReconnectWhileFocused(cb): the same, only while the screen is in front (like useLiveRefresh).
import NetInfo from '@react-native-community/netinfo';
import { useFocusEffect } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';

import { cameBack, isOffline, SHOW_AFTER_MS } from '@/features/network/rules';

let offline = false;
let started = false;
const changeListeners = new Set<(offline: boolean) => void>();
const reconnectListeners = new Set<() => void>();

function start(): void {
  if (started) return;
  started = true;
  NetInfo.addEventListener((state) => {
    const next = isOffline({ isConnected: state.isConnected, isInternetReachable: state.isInternetReachable ?? null });
    const back = cameBack(offline, next);
    if (next === offline) return;
    offline = next;
    changeListeners.forEach((l) => l(next));
    if (back) reconnectListeners.forEach((l) => l());
  });
}

export function onReconnect(cb: () => void): () => void {
  start();
  reconnectListeners.add(cb);
  return () => {
    reconnectListeners.delete(cb);
  };
}

export function useOffline(): boolean {
  const [shown, setShown] = useState(false);
  useEffect(() => {
    start();
    let timer: ReturnType<typeof setTimeout> | undefined;
    const apply = (now: boolean) => {
      if (timer) clearTimeout(timer);
      if (now) timer = setTimeout(() => setShown(true), SHOW_AFTER_MS);
      else setShown(false);
    };
    apply(offline);
    changeListeners.add(apply);
    return () => {
      if (timer) clearTimeout(timer);
      changeListeners.delete(apply);
    };
  }, []);
  return shown;
}

export function useReconnectWhileFocused(cb: () => void): void {
  const latest = useRef(cb);
  useEffect(() => {
    latest.current = cb;
  });
  useFocusEffect(useCallback(() => onReconnect(() => latest.current()), []));
}
