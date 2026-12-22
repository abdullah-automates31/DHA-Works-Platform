import { supabase } from '@/lib/supabase';
import { useKeyedLoad } from '@/lib/useKeyedLoad';

import { parsePaymentDetail, type PaymentDetail } from './rules';

export type PaymentDetailState = { status: 'loading' } | { status: 'error' } | { status: 'missing' } | { status: 'ready'; detail: PaymentDetail };

async function fetchPaymentDetail(id: string): Promise<PaymentDetailState> {
  const { data, error } = await supabase.rpc('my_payment_detail', { p_payment: id });
  // a payment that is not this worker's (or does not exist) is a plain refusal; anything else is a failed load
  if (error) return { status: error.message.includes('not found') ? 'missing' : 'error' };
  const detail = parsePaymentDetail(data);
  return detail ? { status: 'ready', detail } : { status: 'error' };
}

// One payment in full (my_payment_detail, migration 0081): how it was paid, when, what DHA decided, and which dues it paid.
// Reloads each time the screen comes to the front (DHA may have decided it meanwhile).
export function usePaymentDetail(id: string) {
  return useKeyedLoad(id, fetchPaymentDetail);
}
