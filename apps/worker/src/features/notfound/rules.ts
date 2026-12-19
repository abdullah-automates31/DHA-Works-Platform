// "Go Back" on the not-found screen: step back when there is a screen to go back to; otherwise (the address was opened
// directly, for example from a notification or a link) go to the start, which sends the worker to Home or to sign-in.
export type NotFoundAction = 'back' | 'home';

export function backAction(canGoBack: boolean): NotFoundAction {
  return canGoBack ? 'back' : 'home';
}

// "/" has no screen of its own (src/app/index.tsx): it redirects to /home when signed in and to /sign-in otherwise,
// so one target is right for everyone and nothing here needs to know who is signed in.
export const HOME_HREF = '/';
