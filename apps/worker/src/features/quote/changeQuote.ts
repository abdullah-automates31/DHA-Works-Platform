// Changing a sent quote once (?change=1 on the quote screen): may this quote still be changed, and with what does the form start?
// Pure, unit tested. revise_quote checks the same rules again; this only avoids filling in a form that will be refused.
import { isNetworkError } from '../../lib/networkError.ts';
import { inputFromQuote, type QuoteInput } from './rules.ts';

/** Named columns only: public.quotes has column-level grants (migration 0087), an unlisted column would refuse the whole read. */
export const CHANGE_QUOTE_COLUMNS = 'id, status, labour, materials, materials_note, price_revisions';

export type QuoteRow = { id: string; status: string; labour: number | null; materials: number | null; materials_note: string | null; price_revisions: number | null };
export type Revise = { quoteId: string; input: QuoteInput };

export type ChangeQuoteState =
  | { status: 'loading' }
  | { status: 'ready'; revise: Revise }
  /** retry: the quote could not be read, so trying again can help; otherwise the answer is final */
  | { status: 'blocked'; key: 'job.loadFailedBody' | 'quote.errors.network' | 'quote.errors.notAvailable' | 'quote.errors.decided' | 'quote.errors.alreadyChanged'; retry: boolean };

export function changeQuoteState(answer: { data: QuoteRow | null; error: unknown }): ChangeQuoteState {
  const { data, error } = answer;
  if (error) return { status: 'blocked', key: isNetworkError(error) ? 'quote.errors.network' : 'job.loadFailedBody', retry: true };
  if (!data) return { status: 'blocked', key: 'quote.errors.notAvailable', retry: false };
  if (data.status !== 'sent') return { status: 'blocked', key: 'quote.errors.decided', retry: false };
  if ((data.price_revisions ?? 0) >= 1) return { status: 'blocked', key: 'quote.errors.alreadyChanged', retry: false };
  return {
    status: 'ready',
    revise: { quoteId: data.id, input: inputFromQuote({ labour: data.labour ?? 0, materials: data.materials ?? 0, materialsNote: data.materials_note }) },
  };
}
