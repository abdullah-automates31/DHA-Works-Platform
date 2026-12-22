import assert from 'node:assert/strict';
import { test } from 'node:test';

import { createScreen, loadSource, tick } from '../../testing/hooks.ts';
import * as changeQuote from './changeQuote.ts';
import { changeQuoteState, CHANGE_QUOTE_COLUMNS, type QuoteRow } from './changeQuote.ts';

const row: QuoteRow = { id: 'q1', status: 'sent', labour: 1500, materials: 700, materials_note: 'Pipe Rs 700', price_revisions: 0 };

test('a sent quote that was never changed fills in the form', () => {
  assert.deepEqual(changeQuoteState({ data: row, error: null }), {
    status: 'ready',
    revise: { quoteId: 'q1', input: { labour: '1500', withMaterials: true, items: [{ name: 'Pipe', price: '700' }] } },
  });
  const empty = changeQuoteState({ data: { ...row, labour: null, materials: null, materials_note: null, price_revisions: null }, error: null });
  assert.equal(empty.status, 'ready');
});

test('every other answer says why, and offers "Try again" only when that can help', () => {
  const blocked = (data: QuoteRow | null, error: unknown = null) => {
    const s = changeQuoteState({ data, error });
    return s.status === 'blocked' ? [s.key, s.retry] : s.status;
  };
  assert.deepEqual(blocked(null, new TypeError('Network request failed')), ['quote.errors.network', true]);
  assert.deepEqual(blocked(null, { message: 'permission denied', code: '42501' }), ['job.loadFailedBody', true]);
  assert.deepEqual(blocked(null), ['quote.errors.notAvailable', false]);
  assert.deepEqual(blocked({ ...row, status: 'accepted' }), ['quote.errors.decided', false]);
  assert.deepEqual(blocked({ ...row, status: 'withdrawn' }), ['quote.errors.decided', false]);
  assert.deepEqual(blocked({ ...row, price_revisions: 1 }), ['quote.errors.alreadyChanged', false]);
});

test('only named columns are read (public.quotes has column-level grants)', () => {
  assert.deepEqual(CHANGE_QUOTE_COLUMNS.split(', '), Object.keys(row));
});

test('the hook: a late answer for another job is ignored, and Try again reads again', async () => {
  const screen = createScreen();
  const waiting: ((a: unknown) => void)[] = [];
  const query = { select: () => query, eq: () => query, order: () => query, limit: () => query, maybeSingle: () => new Promise((r) => { waiting.push(r); }) };
  const { useChangeQuote } = loadSource(new URL('./useChangeQuote.ts', import.meta.url), { react: screen.react, '@/lib/supabase': { supabase: { from: () => query } }, './changeQuote': changeQuote }) as {
    useChangeQuote: (id: string) => { state: { status: string; revise?: { quoteId: string } }; retry: () => void };
  };
  const render = (id: string) => screen.render(() => useChangeQuote(id));
  render('A');
  render('B');
  waiting[1]!({ data: null, error: { message: 'Network request failed' } });
  await tick();
  assert.equal(render('B').state.status, 'blocked');
  waiting[0]!({ data: row, error: null });
  await tick();
  assert.equal(render('B').state.status, 'blocked', "job A's quote is not shown under job B");
  render('B').retry();
  assert.equal(render('B').state.status, 'loading');
  waiting[2]!({ data: { ...row, id: 'qB' }, error: null });
  await tick();
  assert.equal(render('B').state.revise?.quoteId, 'qB');
});
