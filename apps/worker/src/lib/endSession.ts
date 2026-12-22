// The order of a sign-out, over an injected client so it can be unit tested (lib/signOut.ts wires it to the phone).
export type SignOutScope = 'local' | 'global';

export type SignOutClient = {
  /** Stops push notices to this phone. Needs the session, so it goes first. */
  unregisterPush(): Promise<void>;
  /** The saved session's end time in seconds, or null when there is none or it cannot be read. */
  sessionEndsAt(): Promise<number | null>;
  /** Tells the server and clears the session from the phone. */
  signOut(scope: SignOutScope): Promise<{ error: unknown }>;
  /** Deletes the saved session straight from the phone, without the server. */
  forgetSession(): Promise<void>;
};

const MARGIN_SECONDS = 100; // the auth client renews a session with less than 90 seconds left
export const PUSH_WAIT_MS = 6500; // the two push calls stop by themselves after 3 seconds each; this only guards against a hang

const within = (work: Promise<unknown>, ms: number): Promise<void> =>
  new Promise((resolve) => {
    const timer = setTimeout(resolve, ms);
    const done = () => {
      clearTimeout(timer);
      resolve();
    };
    work.then(done, done);
  });

/** Always ends signed out on this phone, online or not, and never throws. */
export async function endSession(client: SignOutClient, scope: SignOutScope, now: number = Date.now(), pushWaitMs = PUSH_WAIT_MS): Promise<void> {
  await within(client.unregisterPush(), pushWaitMs);
  const endsAt = await client.sessionEndsAt().catch(() => null);
  if (endsAt !== null && endsAt - now / 1000 > MARGIN_SECONDS) {
    const { error } = await client.signOut(scope).catch((thrown: unknown) => ({ error: thrown ?? true }));
    if (!error) return;
  }
  // An expired session: the auth client would first try to renew it, for up to half a minute offline, and then KEEP it. Or the
  // server call failed. Delete the saved session, after which signing out needs no server and only tells the app.
  await client.forgetSession().catch(() => undefined);
  await client.signOut('local').catch(() => undefined);
}
