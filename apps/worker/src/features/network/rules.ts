// The offline bar (worker-app audit, 18 Dec). Pure rules so they can be unit tested; lib/network.ts wires them to NetInfo.
//
// The app does not work offline: nothing is queued. It only says plainly that the phone has no internet, and reloads the screen
// in front when the connection comes back.

export type NetSnapshot = { isConnected: boolean | null; isInternetReachable: boolean | null };

/**
 * Offline only when the phone says so for sure: no network at all, or a network that is known not to reach the internet.
 * Unknown (null, for example in the first moment after start) counts as online, so the bar never flashes on start.
 */
export function isOffline(s: NetSnapshot): boolean {
  return s.isConnected === false || s.isInternetReachable === false;
}

/** The bar waits this long before it shows, so a short drop (a lift, a tunnel) does not make it flicker. */
export const SHOW_AFTER_MS = 1500;

/** True when the connection has just come back: the screen in front reloads then. */
export function cameBack(wasOffline: boolean, nowOffline: boolean): boolean {
  return wasOffline && !nowOffline;
}
