// The real ProfileProvider with stand-ins: the reload that was asked last decides, so an old "active" never covers a new "suspended".
import assert from 'node:assert/strict';
import { test } from 'node:test';

import { createScreen, loadSource, tick } from '../testing/hooks.ts';
import * as newest from './newest.ts';

type Value = { state: { status: string; profile?: { account_status: string } }; refresh: () => Promise<void> };

test('a slow old profile answer does not replace a newer one', async () => {
  const screen = createScreen();
  const waiting: ((status: string | null) => void)[] = [];
  const channel = { on: () => channel, subscribe: () => channel };
  const supabase = {
    from: (table: string) => ({
      select: () => {
        if (table === 'worker_areas') return Promise.resolve({ data: [], error: null });
        const answer = new Promise((resolve) => waiting.push((status) => resolve(status ? { data: { account_status: status }, error: null } : { data: null, error: { message: 'x' } })));
        return { eq: () => ({ maybeSingle: () => answer }) };
      },
    }),
    channel: () => channel,
    removeChannel: () => undefined,
  };
  let provided: Value | undefined;
  const jsx = (_type: unknown, props: { value: Value }) => { provided = props.value; return null; };
  const { ProfileProvider } = loadSource(new URL('./profile.tsx', import.meta.url), {
    react: { ...screen.react, useMemo: (make: () => unknown) => make(), createContext: () => ({ Provider: 'provider' }) },
    'react/jsx-runtime': { jsx },
    'react-native': { AppState: { addEventListener: () => ({ remove: () => undefined }) } },
    './auth': { useAuth: () => ({ session: { user: { id: 'u1' } } }) },
    './network': { onReconnect: () => () => undefined },
    './newest': newest,
    './supabase': { supabase },
  }) as { ProfileProvider: (p: object) => unknown };
  const render = () => { screen.render(() => ProfileProvider({ children: null })); return provided!; };

  void render().refresh();
  assert.equal(waiting.length, 2);
  waiting[1]!('suspended');
  await tick();
  waiting[0]!('active');
  await tick();
  assert.equal(render().state.profile?.account_status, 'suspended');

  void render().refresh();
  waiting[2]!(null);
  await tick();
  assert.equal(render().state.profile?.account_status, 'suspended', 'a failed refresh keeps what is on screen');
});
