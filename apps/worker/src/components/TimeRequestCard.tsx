import { useState } from 'react';
import { Alert, Pressable, StyleSheet, Text, View } from 'react-native';

import { ArrivalPicker } from '@/components/ArrivalPicker';
import { FieldError } from '@/components/onboarding';
import { arrivalSlots, karachiClock, karachiDate } from '@/features/quote/arrival';
import { respondToRequest, windowSlots, type RespondAction, type TimeRequest } from '@/features/quote/timeRequest';
import { t } from '@/i18n';
import { formFailure } from '@/lib/failureText';
import { supabase } from '@/lib/supabase';
import { useActionLock } from '@/lib/useActionLock';
import { colors, fontFamily } from '@/theme';

// The customer asked for another arrival time (migration 0085). The worker accepts it (the exact time, or a time inside the
// window the customer gave), suggests another time on the same day, or declines to proceed.
export function TimeRequestCard({ request, onAnswered }: { request: TimeRequest; onAnswered: () => void }) {
  const [mode, setMode] = useState<'choose' | 'pick' | 'suggest'>('choose');
  const [picked, setPicked] = useState<string | null>(null);
  const { busy: sending, run } = useActionLock();
  const [error, setError] = useState<string | null>(null);

  const day = karachiDate(request.from);
  const now = new Date();
  const isWindow = request.to !== null;
  const inWindow = windowSlots(request, day, now);
  const wholeDay = arrivalSlots(day, now);

  async function send(action: RespondAction, time?: string | null) {
    setError(null);
    const result = await run(() => respondToRequest({ respond: (args) => supabase.rpc('respond_time_request', args) }, request.requestId, action, time));
    if (!result) return; // a second tap while the first is on its way
    if (!result.ok) {
      setError(formFailure(result.key));
      if (result.key === 'timeRequest.errors.gone') onAnswered(); // the customer already moved on: show the real state
      return;
    }
    onAnswered();
  }

  function confirmDecline() {
    Alert.alert(t('timeRequest.declineConfirmTitle'), t('timeRequest.declineConfirmBody'), [
      { text: t('common.cancel'), style: 'cancel' },
      { text: t('timeRequest.declineYes'), style: 'destructive', onPress: () => void send('decline') },
    ]);
  }

  const asked = isWindow
    ? t('timeRequest.askedWindow', { from: karachiClock(request.from), to: karachiClock(request.to) })
    : t('timeRequest.askedExact', { time: karachiClock(request.from) });

  return (
    <View style={styles.card} accessibilityLabel={t('timeRequest.title')}>
      <Text style={styles.title}>{t('timeRequest.title')}</Text>
      <Text style={styles.body}>{asked}</Text>
      <Text style={styles.hint}>{t('timeRequest.currentTime', { time: karachiClock(request.currentStart) })}</Text>

      {mode === 'choose' ? (
        <View style={styles.actions}>
          {isWindow ? (
            <Action label={t('timeRequest.acceptWindow')} onPress={() => setMode('pick')} primary disabled={sending} />
          ) : (
            <Action label={t('timeRequest.acceptExact', { time: karachiClock(request.from) })} onPress={() => void send('accept')} primary disabled={sending} />
          )}
          <Action label={t('timeRequest.suggest')} onPress={() => setMode('suggest')} disabled={sending} />
          <Action label={t('timeRequest.decline')} onPress={confirmDecline} danger disabled={sending} />
        </View>
      ) : null}

      {mode === 'pick' ? (
        <View style={{ gap: 10 }}>
          <Text style={styles.pickTitle}>{t('timeRequest.pickInWindow')}</Text>
          <ArrivalPicker slots={inWindow} value={picked} onChange={setPicked} date={day} range={{ from: request.from, to: request.to }} emptyText={t('timeRequest.noSlots')} />
          <View style={styles.actions}>
            <Action label={t('timeRequest.confirmTime')} onPress={() => void send('accept', picked)} primary disabled={sending || !picked} />
            <Action label={t('common.back')} onPress={() => { setMode('choose'); setPicked(null); }} disabled={sending} />
          </View>
        </View>
      ) : null}

      {mode === 'suggest' ? (
        <View style={{ gap: 10 }}>
          <Text style={styles.pickTitle}>{t('timeRequest.pickOther')}</Text>
          <ArrivalPicker slots={wholeDay} value={picked} onChange={setPicked} date={day} emptyText={t('timeRequest.noSlots')} />
          <View style={styles.actions}>
            <Action label={t('timeRequest.sendSuggestion')} onPress={() => void send('counter', picked)} primary disabled={sending || !picked} />
            <Action label={t('common.back')} onPress={() => { setMode('choose'); setPicked(null); }} disabled={sending} />
          </View>
        </View>
      ) : null}

      {error ? <FieldError>{error}</FieldError> : null}
    </View>
  );
}

function Action({ label, onPress, primary, danger, disabled }: { label: string; onPress: () => void; primary?: boolean; danger?: boolean; disabled?: boolean }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ disabled: Boolean(disabled) }}
      onPress={disabled ? undefined : onPress}
      style={[styles.action, primary && styles.actionPrimary, disabled && { opacity: 0.45 }]}
    >
      <Text style={[styles.actionText, primary && { color: '#fff' }, danger && { color: colors.green }]}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  card: { backgroundColor: '#E0E7F0', borderRadius: 18, padding: 16, gap: 8 },
  title: { fontFamily: fontFamily.extrabold, fontSize: 15, color: '#0B3A73' },
  body: { fontFamily: fontFamily.bold, fontSize: 14, lineHeight: 20, color: colors.ink },
  hint: { fontFamily: fontFamily.regular, fontSize: 12, lineHeight: 17, color: colors.muted },
  pickTitle: { fontFamily: fontFamily.bold, fontSize: 12, color: colors.muted },
  actions: { gap: 8, marginTop: 4 },
  action: { minHeight: 46, borderRadius: 23, backgroundColor: '#fff', borderWidth: 1.5, borderColor: 'rgba(8,43,87,0.18)', alignItems: 'center', justifyContent: 'center', paddingHorizontal: 14 },
  actionPrimary: { backgroundColor: colors.green, borderColor: colors.green },
  actionText: { fontFamily: fontFamily.extrabold, fontSize: 14, color: colors.greenDark },
});
