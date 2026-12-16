import { useLocalSearchParams, useRouter } from 'expo-router';
import { useEffect, useState } from 'react';
import { Alert, KeyboardAvoidingView, Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { PrimaryButton } from '@/components/AuthForm';
import { DetailSkeleton, SkeletonGroup } from '@/components/Skeleton';
import { ChevronLeftIcon } from '@/components/icons';
import { BottomBar, FieldError, LabeledInput } from '@/components/onboarding';
import { formatRupees } from '@/features/home/format';
import { jobHref, statusHref } from '@/features/job/routes';
import { useJob } from '@/features/job/useJob';
import {
  amountDigits,
  buildReviseArgs,
  buildSubmitArgs,
  inputFromQuote,
  ITEM_NAME_MAX,
  MAX_ITEMS,
  computeTotal,
  isQuoteValid,
  materialsTotal,
  parseAmount,
  validateQuote,
  type MaterialItem,
  type QuoteInput,
} from '@/features/quote/rules';
import { useJobInProgress } from '@/features/feed/useJobInProgress';
import { minutesUntilVisit, needsBusyEstimate } from '@/features/quote/busy';
import { arrivalSlots, karachiClock, karachiHm } from '@/features/quote/arrival';
import { ArrivalPicker } from '@/components/ArrivalPicker';
import { shortDate } from '@/features/feed/format';
import { claimJob, reviseQuote } from '@/features/quote/submit';
import { CurrentJobTimeScreen } from '@/components/CurrentJobTimeScreen';
import { Scroll } from '@/components/Scroll';
import { t, type TranslationKey } from '@/i18n';
import { payout, percentText } from '@/features/quote/fee';
import { useFeeRule } from '@/features/quote/useFeeRule';
import { supabase } from '@/lib/supabase';
import { colors, fontFamily } from '@/theme';

// W10 Accept job (was Create quote; worker/screens/w-quote.dc.html). The worker enters labour and materials (list
// optional) and when they will come (0044: the worker's window is the offer; the customer's day is only a request).
// The total shown is a preview: the database computes the real total and re-checks every rule in accept_job. Sending
// it locks the job to this worker (claim-and-lock, migration 0031), so the worker confirms first. With ?change=1 the
// same form changes a sent quote once, before the customer accepts (revise_quote).
export default function QuoteScreen() {
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const { id, change } = useLocalSearchParams<{ id: string; change?: string }>();
  const changing = change === '1';
  const { state, reload } = useJob(id ?? '');
  const job = state.status === 'ready' ? state.job : null;

  const goBack = () => (router.canGoBack() ? router.back() : router.replace(jobHref(id ?? '')));

  return (
    <View style={styles.root}>
      <View style={[styles.top, { paddingTop: insets.top + 8 }]}>
        <Pressable accessibilityRole="button" accessibilityLabel={t('common.back')} onPress={goBack} style={styles.back}>
          <ChevronLeftIcon size={22} color={colors.greenDark} />
        </Pressable>
        <Text style={styles.topTitle}>{t('quote.title')}</Text>
        <View style={{ width: 44 }} />
      </View>

      {state.status === 'loading' ? (
        <SkeletonGroup>
          <DetailSkeleton />
        </SkeletonGroup>
      ) : null}

      {state.status === 'unavailable' ? (
        <Notice title={t('job.unavailableTitle')} body={t('job.unavailableBody')}>
          <PrimaryButton label={t('job.backToJobs')} onPress={() => router.replace('/open-jobs')} showArrow={false} />
        </Notice>
      ) : null}

      {state.status === 'error' ? (
        <Notice title={t('job.loadFailedTitle')} body={t('job.loadFailedBody')}>
          <PrimaryButton label={t('common.retry')} onPress={() => void reload()} showArrow={false} />
        </Notice>
      ) : null}

      {job && job.standing === 'quoted' && changing ? (
        <ChangeQuote jobId={job.id} when={job.when} onDone={() => router.replace(statusHref(job.id))} />
      ) : null}

      {job && job.standing === 'quoted' && !changing ? (
        <Notice title={t('quote.alreadyTitle')} body={t('quote.alreadyBody')}>
          <PrimaryButton label={t('quote.backToJob')} onPress={() => router.replace(jobHref(job.id))} showArrow={false} />
        </Notice>
      ) : null}

      {job && job.standing === 'closed' ? (
        <Notice title={t('job.closedTitle')} body={t('job.closedBody')}>
          <PrimaryButton label={t('job.backToJobs')} onPress={() => router.replace('/open-jobs')} showArrow={false} />
        </Notice>
      ) : null}

      {job && (job.standing === 'none' || job.standing === 'interested') ? (
        <QuoteForm jobId={job.id} when={job.when} preferred={job.preferred} next={{ code: job.code, title: job.title, phase: job.phase }} onAccepted={() => router.replace(statusHref(job.id))} />
      ) : null}
    </View>
  );
}

type Revise = { quoteId: string; input: QuoteInput };

// Loads this worker's sent quote so it can be changed once; anything else (already changed, or the customer has
// decided) shows why it cannot be.
function ChangeQuote({ jobId, when, onDone }: { jobId: string; when: string; onDone: () => void }) {
  const [state, setState] = useState<{ status: 'loading' } | { status: 'blocked'; key: TranslationKey } | { status: 'ready'; revise: Revise }>({ status: 'loading' });
  useEffect(() => {
    let live = true;
    void (async () => {
      const { data, error } = await supabase
        .from('quotes')
        .select('id, status, labour, materials, materials_note, price_revisions')
        .eq('job_id', jobId)
        .order('created_at', { ascending: false })
        .limit(1)
        .maybeSingle();
      if (!live) return;
      if (error || !data) return setState({ status: 'blocked', key: 'quote.errors.generic' });
      if (data.status !== 'sent') return setState({ status: 'blocked', key: 'quote.errors.decided' });
      if ((data.price_revisions ?? 0) >= 1) return setState({ status: 'blocked', key: 'quote.errors.alreadyChanged' });
      setState({
        status: 'ready',
        revise: {
          quoteId: data.id,
          input: inputFromQuote({ labour: data.labour ?? 0, materials: data.materials ?? 0, materialsNote: data.materials_note }),
        },
      });
    })();
    return () => {
      live = false;
    };
  }, [jobId]);

  if (state.status === 'loading') {
    return (
      <SkeletonGroup>
        <DetailSkeleton />
      </SkeletonGroup>
    );
  }
  if (state.status === 'blocked') {
    return (
      <Notice title={t('quote.changeTitle')} body={t(state.key)}>
        <PrimaryButton label={t('quote.backToJob')} onPress={onDone} showArrow={false} />
      </Notice>
    );
  }
  return <QuoteForm jobId={jobId} when={when} onAccepted={onDone} revise={state.revise} />;
}

type Preferred = { date: string | null; from: string | null };

function QuoteForm({ jobId, when, preferred, next, onAccepted, revise }: { jobId: string; when: string; preferred?: Preferred; next?: { code: string; title: string; phase: number }; onAccepted: () => void; revise?: Revise }) {
  const router = useRouter();
  const [input, setInput] = useState<QuoteInput>(revise?.input ?? { labour: '', withMaterials: false, items: [{ name: '', price: '' }] });
  const inProgress = useJobInProgress();
  const busy = Boolean(inProgress);
  // the database refused for a missing estimate (its window is a setting and may differ from the app's default): ask after all
  const [forced, setForced] = useState(false);
  // A worker in the middle of another job is asked about the current job (design W12d, its own screen after the price) only when
  // the customer's visit is soon (migration 0070). A visit tomorrow needs no question. Changing a sent quote never asks again.
  // A job with only a DAY (0085): the worker proposes the arrival time. An older job that already has a customer-chosen time
  // keeps it (no time is sent).
  const needsArrival = !revise && Boolean(preferred?.date) && !preferred?.from;
  const [arrival, setArrival] = useState<string | null>(null);
  const slots = needsArrival ? arrivalSlots(preferred?.date ?? null, new Date()) : [];
  // the busy-worker question depends on the time the worker will actually arrive
  const effective: Preferred | undefined = preferred && needsArrival ? { date: preferred.date, from: karachiHm(arrival) } : preferred;
  const soon = Boolean(effective) && Boolean(effective?.from) && needsBusyEstimate(effective as Preferred, new Date());
  const needsBusyTime = busy && !revise && (soon || forced);
  const [step, setStep] = useState<'price' | 'time'>('price');
  const [touched, setTouched] = useState(false);
  const [sending, setSending] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const set = (patch: Partial<QuoteInput>) => {
    setInput((current) => ({ ...current, ...patch }));
    if (error) setError(null);
  };

  const errors = validateQuote(input);
  const valid = isQuoteValid(input) && (!needsArrival || arrival !== null);
  const labour = parseAmount(input.labour);
  const materials = materialsTotal(input);
  const total = computeTotal(input);
  const feeRule = useFeeRule();
  const pay = payout(labour, materials, feeRule);

  const setItem = (index: number, patch: Partial<MaterialItem>) =>
    set({ items: input.items.map((item, n) => (n === index ? { ...item, ...patch } : item)) });
  const addItem = () => input.items.length < MAX_ITEMS && set({ items: [...input.items, { name: '', price: '' }] });
  const removeItem = (index: number) => {
    const rest = input.items.filter((_, n) => n !== index);
    set({ items: rest.length > 0 ? rest : [{ name: '', price: '' }] });
  };

  async function accept(busyMinutes: number | null = null) {
    setError(null);
    setSending(true);
    const result = revise
      ? await reviseQuote({ reviseQuote: (args) => supabase.rpc('revise_quote', args) }, buildReviseArgs(revise.quoteId, input))
      : await claimJob({ acceptJob: (args) => supabase.rpc('accept_job', args) }, buildSubmitArgs(jobId, input, needsBusyTime ? busyMinutes : null, needsArrival ? arrival : null));
    setSending(false);
    if (result.ok) {
      onAccepted(); // claimed: locked to this worker until the customer decides (0043); changed: the customer is told (0044)
      return;
    }
    if (result.key === 'quote.errors.busyEta') {
      setForced(true);
      setStep('time'); // the database wants the answer after all: show the screen that asks for it
    }
    setError(t(result.key));
  }

  function confirmAndSend(busyMinutes: number | null) {
    // Accepting locks the job to this worker, so ask first.
    const ask = revise
      ? { title: t('quote.changeConfirmTitle'), body: t('quote.changeConfirmBody', { total: formatRupees(total) }), yes: t('quote.changeConfirmYes') }
      : { title: t('quote.confirmTitle'), body: t('quote.confirmBody', { total: formatRupees(total) }), yes: t('quote.confirmYes') };
    Alert.alert(ask.title, ask.body, [
      { text: t('common.cancel'), style: 'cancel' },
      { text: ask.yes, onPress: () => void accept(busyMinutes) },
    ]);
  }

  function onSend() {
    if (sending) return;
    setTouched(true);
    if (!valid) return;
    if (needsBusyTime) {
      setError(null);
      setStep('time'); // the price is filled in: now ask how long the current job will take
      return;
    }
    confirmAndSend(null);
  }

  return (
    <>
      <KeyboardAvoidingView style={{ flex: 1 }} behavior="padding">
        <Scroll contentContainerStyle={styles.content} keyboardShouldPersistTaps="handled" keyboardDismissMode="on-drag">
          <LabeledInput
            label={t('quote.labour')}
            value={input.labour}
            onChangeText={(v) => set({ labour: amountDigits(v) })}
            keyboardType="number-pad"
            maxLength={7}
          />

          <View style={{ gap: 6 }}>
            <Text style={styles.label}>{t('quote.materialsToggle')}</Text>
            <View style={styles.pills}>
              <Choice label={t('quote.withMaterials')} on={input.withMaterials} onPress={() => set({ withMaterials: true })} />
              <Choice label={t('quote.withoutMaterials')} on={!input.withMaterials} onPress={() => set({ withMaterials: false })} />
            </View>
          </View>

          {input.withMaterials ? (
            <View style={styles.items}>
              <Text style={styles.label}>{t('quote.materialsList')}</Text>
              {input.items.map((item, index) => (
                <View key={index} style={styles.itemRow}>
                  <View style={{ flex: 1 }}>
                    <LabeledInput
                      label={t('quote.itemName')}
                      onCard
                      value={item.name}
                      onChangeText={(v) => setItem(index, { name: v.slice(0, ITEM_NAME_MAX) })}
                      placeholder={t('quote.itemNamePlaceholder')}
                      maxLength={ITEM_NAME_MAX}
                      invalid={touched && errors.items === true && item.name.trim() === '' && parseAmount(item.price) > 0}
                    />
                  </View>
                  <View style={{ width: 104 }}>
                    <LabeledInput
                      label={t('quote.itemPrice')}
                      onCard
                      value={item.price}
                      onChangeText={(v) => setItem(index, { price: amountDigits(v) })}
                      keyboardType="number-pad"
                      maxLength={7}
                      invalid={touched && errors.items === true && item.name.trim() !== '' && parseAmount(item.price) === 0}
                    />
                  </View>
                  {input.items.length > 1 ? (
                    <Pressable accessibilityRole="button" accessibilityLabel={t('quote.removeItem')} onPress={() => removeItem(index)} style={styles.remove}>
                      <Text style={styles.removeText}>×</Text>
                    </Pressable>
                  ) : null}
                </View>
              ))}
              {input.items.length < MAX_ITEMS ? (
                <Pressable accessibilityRole="button" onPress={addItem} style={styles.addItem}>
                  <Text style={styles.addItemText}>{t('quote.addItem')}</Text>
                </Pressable>
              ) : null}
              <View style={styles.itemsTotal}>
                <Text style={styles.label}>{t('quote.materialsAuto')}</Text>
                <Text style={styles.itemsTotalValue}>{formatRupees(materials)}</Text>
              </View>
              {touched && errors.items ? <FieldError>{t('quote.errors.itemsHint')}</FieldError> : null}

              <Text style={styles.billHint}>{t('quote.billLater')}</Text>
            </View>
          ) : null}

          {revise ? <Text style={styles.warning}>{t('quote.changeWarning')}</Text> : null}
          {/* The booked-time note is true only for a job with a real date; an old as-soon-as-possible job says so instead. */}
          {busy && preferred?.date ? <Text style={styles.warning}>{t('quote.busyVisitNote')}</Text> : null}
          {busy && preferred && !preferred.date ? <Text style={styles.warning}>{t('quote.busyAsapNote')}</Text> : null}
          {needsArrival ? (
            <View style={styles.visitBox} accessibilityLabel={t('quote.arrivalTitle')}>
              <Text style={styles.visitBoxTitle}>{t('quote.arrivalTitle')}</Text>
              <Text style={styles.billHint}>{t('quote.arrivalDay', { day: preferred?.date ? shortDate(preferred.date) : '' })}</Text>
              <ArrivalPicker slots={slots} value={arrival} date={preferred?.date ?? null} onChange={(iso) => { setArrival(iso); if (error) setError(null); }} emptyText={t('quote.arrivalNoSlots')} />
              {touched && !arrival && slots.length > 0 ? <FieldError>{t('quote.arrivalNone')}</FieldError> : null}
              <Text style={styles.billHint}>{t('quote.arrivalHint')}</Text>
            </View>
          ) : (
            <View style={styles.visitBox} accessibilityLabel={t('quote.visitTitle')}>
              <Text style={styles.visitBoxTitle}>{t('quote.visitTitle')}</Text>
              <Text style={styles.visitBoxTime}>{when || t('quote.visitNone')}</Text>
              <Text style={styles.billHint}>{t('quote.visitHint')}</Text>
            </View>
          )}

          <View style={styles.preview} accessibilityLabel={t('quote.preview')}>
            <Text style={styles.previewTitle}>{t('quote.preview')}</Text>
            <Line label={t('quote.labourLine')} value={formatRupees(labour)} />
            {materials > 0 ? <Line label={t('quote.materialsLine')} value={formatRupees(materials)} /> : null}
            <View style={styles.rule} />
            <View style={styles.totalRow}>
              <Text style={styles.totalLabel}>{t('quote.total')}</Text>
              <Text style={styles.totalValue}>{formatRupees(total)}</Text>
            </View>
            {needsArrival ? (arrival ? <Text style={styles.visit}>{t('quote.visitFixed', { when: `${preferred?.date ? shortDate(preferred.date) : ''}, ${karachiClock(arrival)}` })}</Text> : null) : when ? <Text style={styles.visit}>{t('quote.visitFixed', { when })}</Text> : null}
          </View>

          {pay.fee > 0 ? (
            <View style={styles.preview} accessibilityLabel={t('quote.payoutTitle')}>
              <Text style={styles.previewTitle}>{t('quote.payoutTitle')}</Text>
              <Line label={t('quote.payoutTotal')} value={formatRupees(pay.total)} />
              <Line label={pay.byMinimum ? t('quote.payoutFeeMin') : t('quote.payoutFeeRule', { percent: percentText(feeRule.percent) })} value={`- ${formatRupees(pay.fee)}`} />
              <View style={styles.rule} />
              <View style={styles.totalRow}>
                <Text style={styles.totalLabel}>{t('quote.payoutGet')}</Text>
                <Text style={styles.totalValue}>{formatRupees(pay.youGet)}</Text>
              </View>
              <Text style={styles.visit}>{t('quote.payoutNote')}</Text>
            </View>
          ) : null}

          <Text style={styles.fine}>{t('quote.fine')}</Text>
          {touched && errors.total ? <FieldError>{t('quote.errors.totalHint')}</FieldError> : null}
          {error ? <FieldError>{error}</FieldError> : null}
        </Scroll>
        <BottomBar hideArrow label={revise ? t('quote.changeSend') : needsBusyTime ? t('common.continue') : t('quote.send')} onPress={onSend} loading={sending} disabled={!valid} />
      </KeyboardAvoidingView>

      {step === 'time' && inProgress && next ? (
        <CurrentJobTimeScreen
          current={inProgress}
          next={{ ...next, when }}
          visitWhen={needsArrival && arrival ? `${preferred?.date ? shortDate(preferred.date) : ''}, ${karachiClock(arrival)}` : when}
          freeByMinutes={minutesUntilVisit(effective ?? { date: null, from: null }, new Date())}
          sending={sending}
          error={error}
          onBack={() => {
            setError(null);
            setStep('price');
          }}
          onOpenCurrent={() => router.push(statusHref(inProgress.id))}
          onSend={(minutes) => confirmAndSend(minutes)}
        />
      ) : null}
    </>
  );
}

function Choice({ label, on, disabled, onPress }: { label: string; on: boolean; disabled?: boolean; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: on, disabled: Boolean(disabled) }}
      onPress={disabled ? undefined : onPress}
      style={[styles.pill, on && styles.pillOn, disabled && { opacity: 0.4 }]}
    >
      <Text style={[styles.pillText, on && { color: colors.onSelected }]} numberOfLines={1}>
        {label}
      </Text>
    </Pressable>
  );
}

function Line({ label, value }: { label: string; value: string }) {
  return (
    <View style={styles.line}>
      <Text style={styles.lineLabel} numberOfLines={2}>
        {label}
      </Text>
      <Text style={styles.lineValue}>{value}</Text>
    </View>
  );
}

function Notice({ title, body, children }: { title: string; body: string; children: React.ReactNode }) {
  return (
    <View style={styles.notice}>
      <Text style={styles.noticeTitle}>{title}</Text>
      <Text style={styles.noticeBody}>{body}</Text>
      {children}
    </View>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: colors.background },
  top: { flexDirection: 'row', alignItems: 'center', gap: 12, paddingHorizontal: 20, paddingBottom: 12 },
  back: { width: 44, height: 44, borderRadius: 22, backgroundColor: '#fff', alignItems: 'center', justifyContent: 'center' },
  topTitle: { flex: 1, textAlign: 'center', fontFamily: fontFamily.extrabold, fontSize: 18, color: colors.ink },
  content: { paddingHorizontal: 20, paddingTop: 4, paddingBottom: 24, gap: 10 },
  pair: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  label: { fontFamily: fontFamily.bold, fontSize: 12, color: colors.muted },
  items: { backgroundColor: '#fff', borderRadius: 18, padding: 14, gap: 8 },
  itemRow: { flexDirection: 'row', gap: 8, alignItems: 'flex-start' },
  remove: { width: 44, height: 44, marginTop: 20, alignItems: 'center', justifyContent: 'center' },
  removeText: { fontFamily: fontFamily.extrabold, fontSize: 22, color: colors.muted },
  addItem: { height: 44, borderRadius: 20, borderWidth: 1.5, borderColor: colors.green, alignItems: 'center', justifyContent: 'center' },
  addItemText: { fontFamily: fontFamily.extrabold, fontSize: 13, color: colors.greenDark },
  warning: { fontFamily: fontFamily.bold, fontSize: 13, lineHeight: 18, color: colors.greenDark },
  billHint: { fontFamily: fontFamily.regular, fontSize: 12, lineHeight: 17, color: colors.muted },
  itemsTotal: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  itemsTotalValue: { fontFamily: fontFamily.extrabold, fontSize: 14, color: colors.ink },
  pills: { flexDirection: 'row', gap: 6 },
  pill: { flex: 1, minWidth: 0, height: 40, borderRadius: 20, backgroundColor: '#fff', alignItems: 'center', justifyContent: 'center' },
  pillOn: { backgroundColor: colors.selected },
  pillText: { fontFamily: fontFamily.bold, fontSize: 13, color: colors.ink },
  preview: { backgroundColor: '#fff', borderRadius: 20, paddingVertical: 14, paddingHorizontal: 16, gap: 6, borderWidth: 1.5, borderColor: 'rgba(8,43,87,0.18)' },
  previewTitle: { fontFamily: fontFamily.bold, fontSize: 12, letterSpacing: 0.6, color: colors.muted },
  line: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'flex-start', gap: 12 },
  lineLabel: { flex: 1, fontFamily: fontFamily.regular, fontSize: 13, color: colors.ink },
  lineValue: { fontFamily: fontFamily.extrabold, fontSize: 13, color: colors.ink },
  rule: { height: 1, backgroundColor: '#D3DEEA' },
  totalRow: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  totalLabel: { fontFamily: fontFamily.extrabold, fontSize: 13, color: colors.ink },
  totalValue: { fontFamily: fontFamily.extrabold, fontSize: 20, color: colors.ink },
  visit: { fontFamily: fontFamily.bold, fontSize: 12, color: colors.muted },
  visitBox: { borderRadius: 16, backgroundColor: '#F4F6F9', padding: 14, gap: 4 },
  visitBoxTitle: { fontFamily: fontFamily.bold, fontSize: 12, color: colors.muted },
  visitBoxTime: { fontFamily: fontFamily.extrabold, fontSize: 17, color: colors.ink },
  fine: { fontFamily: fontFamily.regular, fontSize: 12, lineHeight: 17, color: colors.muted },
  notice: { margin: 20, backgroundColor: colors.mint, borderRadius: 18, padding: 16, gap: 10 },
  noticeTitle: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.greenDark },
  noticeBody: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.muted },
});

/** The preview line for the time being picked: "Tomorrow, 10 AM". */
