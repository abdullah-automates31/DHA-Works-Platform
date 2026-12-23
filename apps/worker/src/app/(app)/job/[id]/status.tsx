import { useLocalSearchParams, useRouter } from 'expo-router';
import { useMemo, useState } from 'react';
import { Alert, KeyboardAvoidingView, Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { PrimaryButton } from '@/components/AuthForm';
import { BusyEtaDialog } from '@/components/BusyEtaDialog';
import { TimeRequestCard } from '@/components/TimeRequestCard';
import { DetailSkeleton, SkeletonGroup } from '@/components/Skeleton';
import { Avatar, StatusChip, TimelineCard, whoLine } from '@/components/MyJobParts';
import { ChevronLeftIcon, ChevronRightIcon, PhoneIcon, UserIcon } from '@/components/icons';
import { BottomBar, FieldError } from '@/components/onboarding';
import { Scroll } from '@/components/Scroll';
import { formatRupees } from '@/features/home/format';
import { waitsForStaff, withdrawCancellation } from '@/features/cancel/rules';
import { cancelHref, cashHref, changeQuoteHref, jobDetailsHref, quoteHref, reportHref } from '@/features/job/routes';
import { visitText } from '@/features/quote/visit';
import { pickImage } from '@/features/documents/pick';
import { attachBill, buildBillPath, canResendBill, completeJob, startJob, type ActionClient, type ActionResult, type Bill } from '@/features/myjobs/actions';
import { canCall, canReport, canRequestCancellation, closureView, dialable, hidesStatusNote, isOverdue, jobKind, noteFor, overdueByText, primaryAction, timeline, type JobKind } from '@/features/myjobs/rules';
import { useJobStatus } from '@/features/myjobs/useJobStatus';
import { useJobInProgress } from '@/features/feed/useJobInProgress';
import { t, type TranslationKey } from '@/i18n';
import { callPhone } from '@/lib/call';
import { useNow } from '@/lib/useNow';
import { useAuth } from '@/lib/auth';
import { isNetworkError } from '@/lib/networkError';
import { supabase } from '@/lib/supabase';
import { useActionLock } from '@/lib/useActionLock';
import { colors, fontFamily } from '@/theme';

// W12 Job status (worker/screens/w-status.dc.html): the job, a note for the current stage, the timeline and the
// next action. Start job and Mark complete call start_job and complete_job; a material bill photo is uploaded first
// when the accepted quote had materials. The resident's contact details are shown only on a job the worker won.
export default function JobStatusScreen() {
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const { session } = useAuth();
  const { id } = useLocalSearchParams<{ id: string }>();
  const { state, reload } = useJobStatus(id ?? '');
  const { busy, run: locked } = useActionLock();
  const [error, setError] = useState<string | null>(null);
  // A bill that could not be sent stays in memory, so "Try again" sends the same photo without taking it again.
  const [resend, setResend] = useState<(() => void) | null>(null);
  // A worker who took this job while another is in progress says how long that one will take (0057).
  const inProgress = useJobInProgress();
  const [etaLater, setEtaLater] = useState(false);
  const { busy: etaSending, run: etaLocked } = useActionLock();
  const [etaError, setEtaError] = useState<string | null>(null);
  const userId = session?.user.id ?? '';

  const goBack = () => (router.canGoBack() ? router.back() : router.replace('/my-jobs'));

  const client = useMemo<ActionClient>(() => ({
    startJob: (jobId) => supabase.rpc('start_job', { p_job_id: jobId }),
    completeJob: (jobId, billPath) => supabase.rpc('complete_job', { p_job_id: jobId, p_bill_path: billPath ?? undefined }),
    attachBill: (jobId, billPath) => supabase.rpc('attach_material_bill', { p_job_id: jobId, p_bill_path: billPath }),
    uploadBill: async (bytes, mime, extension) => {
      const path = buildBillPath(userId, extension, Date.now(), Math.random().toString(16).slice(2, 10));
      const { error: uploadError } = await supabase.storage.from('job-media').upload(path, bytes, { contentType: mime, upsert: false });
      return { path: uploadError ? null : path, error: uploadError };
    },
    deleteBill: (path) => supabase.storage.from('job-media').remove([path]),
  }), [userId]);

  async function run<K extends TranslationKey>(action: () => Promise<{ ok: true } | { ok: false; key: K }>, after?: () => void, again?: (key: K) => (() => void) | null) {
    const result = await locked(() => {
      setError(null);
      setResend(null);
      return action();
    });
    if (!result) return; // a second tap while the first is on its way
    if (!result.ok) {
      setError(t(result.key));
      const retry = again?.(result.key) ?? null;
      setResend(() => retry);
      void reload(); // the job may have changed (for example it was cancelled): show the real state
      return;
    }
    await reload();
    after?.();
  }

  function confirmStart(jobId: string) {
    Alert.alert(t('myjobs.startConfirmTitle'), t('myjobs.startConfirmBody'), [
      { text: t('common.cancel'), style: 'cancel' },
      { text: t('myjobs.startJob'), onPress: () => void run(() => startJob(client, jobId)) },
    ]);
  }

  async function takeBill(source: 'camera' | 'library'): Promise<Bill | null> {
    const picked = await pickImage(source, { kind: 'evidence' });
    if (picked.status === 'ok') return { bytes: picked.file.bytes, mime: picked.file.mime };
    if (picked.status === 'denied') setError(t('documents.errors.permission'));
    else if (picked.status === 'error') setError(t('documents.errors.pickFailed'));
    return null;
  }

  // Sends a bill photo; after a failure that has nothing to do with the photo or the job the same photo can be sent again.
  function sendBill(send: () => Promise<ActionResult>, after?: () => void) {
    void run(send, after, (key) => (canResendBill(key) ? () => sendBill(send, after) : null));
  }

  // Attach (or change) the bill photo: allowed any time while the job is in progress.
  function addBill(jobId: string) {
    const attach = (bill: Bill | null) => {
      if (bill) sendBill(() => attachBill(client, { jobId, bill }));
    };
    Alert.alert(t('myjobs.billTitle'), t('myjobs.billAttachBody'), [
      { text: t('documents.menu.takePhoto'), onPress: () => void takeBill('camera').then(attach) },
      { text: t('documents.menu.chooseLibrary'), onPress: () => void takeBill('library').then(attach) },
      { text: t('documents.menu.cancel'), style: 'cancel' },
    ]);
  }

  function finish(jobId: string, materials: number, billAttached: boolean) {
    const complete = (bill: Bill | null) => {
      const send = () => completeJob(client, { jobId, materials, bill, billAttached });
      const after = () => router.push(cashHref(jobId));
      if (bill) sendBill(send, after);
      else void run(send, after);
    };
    if (materials > 0 && !billAttached) {
      // The accepted quote had materials: the bill photo is required before the job can be completed.
      Alert.alert(t('myjobs.billMissingTitle'), t('myjobs.billMissingBody'), [
        { text: t('documents.menu.takePhoto'), onPress: () => void takeBill('camera').then((bill) => bill && complete(bill)) },
        { text: t('documents.menu.chooseLibrary'), onPress: () => void takeBill('library').then((bill) => bill && complete(bill)) },
        { text: t('documents.menu.cancel'), style: 'cancel' },
      ]);
      return;
    }
    Alert.alert(t('myjobs.completeConfirmTitle'), t('myjobs.completeConfirmBody'), [
      { text: t('common.cancel'), style: 'cancel' },
      { text: t('myjobs.markComplete'), onPress: () => complete(null) },
    ]);
  }

  const ready = state.status === 'ready' ? state : null;
  const etaOwed = ready?.extras.busyEtaPending === true && ready.extras.quoteId !== null;

  async function sendEta(minutes: number) {
    const quoteId = ready?.extras.quoteId;
    if (!quoteId) return;
    const answer = await etaLocked(async () => {
      setEtaError(null);
      return supabase.rpc('set_busy_eta', { p_quote_id: quoteId, p_minutes: minutes });
    });
    if (!answer) return; // a second tap while the first is on its way
    if (answer.error) {
      setEtaError(t(/between 5 minutes/.test(answer.error.message) ? 'quote.busyRange' : isNetworkError(answer.error) ? 'quote.errors.network' : 'quote.busySendFailed'));
      void reload();
      return;
    }
    await reload();
  }
  const job = ready?.job ?? null;
  const kind: JobKind | null = job ? jobKind(job) : null;
  const canChangeQuote = kind === 'quoted' && ready?.extras.quoteStatus === 'sent' && ready.extras.quoteRevision === 0 && !ready.extras.timeRequest;
  const action = kind && job ? primaryAction(kind, job.cashRecorded === true, canChangeQuote) : null;
  // Refreshed every minute, so the overdue state and "Overdue by 5 hours" stay right while the screen stays open.
  const now = useNow();
  const visitLine = ready && (kind === 'quoted' || kind === 'scheduled') ? visitText(ready.extras.visitStart, ready.extras.visitEnd, now) : '';
  const phone = job && kind && canCall(kind) ? dialable(job.residentPhone) : null;
  // The agreed time passed two hours ago and the job was never started (migration 0088): ask what happened.
  const overdue = Boolean(kind) && isOverdue(kind as JobKind, ready?.extras.visitStart, now);
  // A cancelled, expired or closed job says why and when it closed (migration 0099); the staff member is never named.
  const closure = job ? closureView(job) : null;

  function confirmWithdraw(requestId: string) {
    Alert.alert(t('myjobs.withdrawConfirmTitle'), t('myjobs.withdrawConfirmBody'), [
      { text: t('common.cancel'), style: 'cancel' },
      {
        text: t('myjobs.withdraw'),
        onPress: () =>
          void run(() =>
            withdrawCancellation(
              {
                request: async () => ({ error: null }),
                withdraw: (rid) => supabase.rpc('withdraw_cancellation_request', { p_request_id: rid }),
              },
              requestId,
            ),
          ),
      },
    ]);
  }

  function onMain() {
    if (!job || !kind || !ready) return;
    switch (action) {
      case 'create_quote':
        router.push(quoteHref(job.id));
        break;
      case 'change_quote':
        router.push(changeQuoteHref(job.id));
        break;
      case 'start':
        confirmStart(job.id);
        break;
      case 'complete':
        finish(job.id, ready.extras.materials, ready.extras.billAttached);
        break;
      case 'record_cash':
        router.push(cashHref(job.id));
        break;
      case 'find_jobs':
        router.navigate('/open-jobs');
        break;
      case 'help':
        router.push('/help');
        break;
      default:
        router.navigate('/my-jobs');
    }
  }

  const label =
    action === 'create_quote' ? t('myjobs.createQuote')
    : action === 'waiting' ? t('myjobs.waiting')
    : action === 'change_quote' ? t('myjobs.changeQuote')
    : action === 'start' ? t('myjobs.startJob')
    : action === 'complete' ? t('myjobs.markComplete')
    : action === 'record_cash' ? t('myjobs.recordCash')
    : action === 'find_jobs' ? t('myjobs.findJobs')
    : action === 'help' ? t('myjobs.contactSupport')
    : t('myjobs.backToMyJobs');
  const soft = action === 'waiting' || action === 'back' || action === 'help';

  return (
    <View style={styles.root}>
      <View style={[styles.top, { paddingTop: insets.top + 8 }]}>
        <Pressable accessibilityRole="button" accessibilityLabel={t('common.back')} onPress={goBack} style={styles.back}>
          <ChevronLeftIcon size={22} color={colors.greenDark} />
        </Pressable>
        <Text style={styles.topTitle} numberOfLines={1}>
          {job ? t('job.title', { code: job.code }) : ''}
        </Text>
        <View style={{ width: 44 }} />
      </View>

      {state.status === 'loading' ? (
        <SkeletonGroup>
          <DetailSkeleton />
        </SkeletonGroup>
      ) : null}

      {state.status === 'unavailable' ? (
        <Message title={t('job.unavailableTitle')} body={t('job.unavailableBody')}>
          <PrimaryButton label={t('myjobs.backToMyJobs')} onPress={() => router.replace('/my-jobs')} showArrow={false} />
        </Message>
      ) : null}

      {state.status === 'error' ? (
        <Message title={t('job.loadFailedTitle')} body={t('job.loadFailedBody')}>
          <PrimaryButton label={t('common.retry')} onPress={() => void reload()} showArrow={false} />
        </Message>
      ) : null}

      {ready && job && kind ? (
        <KeyboardAvoidingView style={{ flex: 1 }} behavior="padding">
          <BusyEtaDialog visible={etaOwed && !etaLater} currentJobTitle={inProgress?.title ?? ''} sending={etaSending} error={etaError} onSend={(m) => void sendEta(m)} onLater={() => setEtaLater(true)} />
          <Scroll contentContainerStyle={styles.content} keyboardShouldPersistTaps="handled">
            {ready.extras.timeRequest ? <TimeRequestCard request={ready.extras.timeRequest} onAnswered={() => void reload()} /> : null}
            {etaOwed ? (
              <Pressable accessibilityRole="button" onPress={() => setEtaLater(false)} style={styles.etaBanner}>
                <Text style={styles.etaBannerText}>{t('quote.busyBanner')}</Text>
                <Text style={styles.etaBannerLink}>{t('quote.busyBannerButton')}</Text>
              </Pressable>
            ) : null}
            <View style={styles.card}>
              <View style={styles.cardTop}>
                <StatusChip kind={kind} overdue={overdue} />
                <Text style={styles.price}>
                  {job.myQuoteTotal !== null && kind !== 'not_chosen' ? formatRupees(job.myQuoteTotal) : kind === 'interested' ? t('myjobs.noQuoteYet') : ''}
                </Text>
              </View>
              <Pressable accessibilityRole="link" onPress={() => router.push(jobDetailsHref(job.id))} style={styles.titleRow}>
                <Text style={styles.title} numberOfLines={2}>
                  {job.title}
                </Text>
                <View style={styles.detailsLink}>
                  <Text style={styles.detailsText}>{t('myjobs.jobDetails')}</Text>
                  <ChevronRightIcon size={16} color={colors.green} />
                </View>
              </Pressable>
              <View style={styles.who}>
                {job.residentName ? (
                  <Avatar name={job.residentName} />
                ) : (
                  <View style={styles.genericAvatar}>
                    <UserIcon size={18} color="#0B3A73" />
                  </View>
                )}
                <Text style={styles.whoText} numberOfLines={1}>
                  {whoLine(job)}
                </Text>
                {phone ? (
                  <Pressable accessibilityRole="button" accessibilityLabel={t('myjobs.call')} onPress={() => void callPhone(phone)} style={styles.call}>
                    <PhoneIcon size={18} color={colors.greenDark} />
                    <Text style={styles.callText}>{t('myjobs.call')}</Text>
                  </Pressable>
                ) : null}
              </View>
            </View>

            {hidesStatusNote(kind, closure) ? null : (
              <View style={[styles.note, (kind === 'cancelled' || kind === 'disputed' || kind === 'expired') && { backgroundColor: colors.chip.declined.bg }]}>
                <Text style={styles.noteHead}>{noteFor(job, kind, now, canChangeQuote).headline}</Text>
                <Text style={styles.noteBody}>{noteFor(job, kind, now, canChangeQuote).body}</Text>
                {visitLine && !overdue ? <Text style={styles.noteHead}>{t('visit.yours', { when: visitLine })}</Text> : null}
                {kind === 'in_progress' && ready.extras.materials > 0 && !ready.extras.billAttached ? <Text style={styles.noteBody}>{t('myjobs.billNeeded')}</Text> : null}
              </View>
            )}

            {overdue ? (
              <View style={[styles.note, { backgroundColor: colors.chip.declined.bg }]} accessibilityRole="alert">
                <Text style={styles.noteHead}>{t('myjobs.overdueTitle')}</Text>
                <Text style={styles.noteHead}>{overdueByText(ready?.extras.visitStart, now)}</Text>
                <Text style={styles.noteBody}>{t('myjobs.overdueBody')}</Text>
                <Text style={styles.noteBody}>{t('myjobs.overdueCallHint')}</Text>
                {/* Ways to manage a late visit: call the customer (explain, agree another time), ask DHA, or say the visit cannot happen. Nothing here closes the job. */}
                <View style={styles.overdueRow}>
                  {phone ? (
                    <Pressable accessibilityRole="button" onPress={() => void callPhone(phone)} style={[styles.reportBtn, styles.outline, { backgroundColor: '#fff' }]}>
                      <Text style={[styles.reportText, { color: colors.greenDark }]}>{t('myjobs.callCustomer')}</Text>
                    </Pressable>
                  ) : null}
                  <Pressable accessibilityRole="button" onPress={() => router.push('/help')} style={[styles.reportBtn, styles.outline, { backgroundColor: '#fff' }]}>
                    <Text style={[styles.reportText, { color: colors.green }]}>{t('myjobs.contactSupport')}</Text>
                  </Pressable>
                </View>
                <Pressable accessibilityRole="button" onPress={() => router.push(cancelHref(job.id))} style={[styles.reportBtn, styles.outline, { backgroundColor: '#fff' }]}>
                  <Text style={[styles.reportText, { color: colors.green }]}>{t('myjobs.overdueCouldNot')}</Text>
                </Pressable>
              </View>
            ) : null}

            {closure ? (
              <View style={[styles.note, { backgroundColor: colors.chip.declined.bg }]} accessibilityRole="alert">
                <Text style={styles.noteHead}>{closure.title}</Text>
                {closure.lines.map((line) => (
                  <Text key={line} style={styles.noteBody}>
                    {line}
                  </Text>
                ))}
              </View>
            ) : null}

            {/* The material bill is attached any time from Scheduled until Mark complete (migration 0093), and is required when the quote has materials. */}
            {ready.extras.materials > 0 && (kind === 'scheduled' || kind === 'in_progress') ? (
              <View style={styles.billCard}>
                <Text style={styles.noteHead}>{t(ready.extras.billAttached ? 'myjobs.billAddedTitle' : 'myjobs.billAddTitle')}</Text>
                <Text style={styles.noteBody}>{t(ready.extras.billAttached ? 'myjobs.billAddedBody' : 'myjobs.billAddBody')}</Text>
                <Pressable accessibilityRole="button" onPress={() => addBill(job.id)} disabled={busy} style={[styles.reportBtn, styles.outline]}>
                  <Text style={[styles.reportText, { color: colors.green }]}>{t(ready.extras.billAttached ? 'myjobs.billChange' : 'myjobs.billAdd')}</Text>
                </Pressable>
              </View>
            ) : null}

            <TimelineCard
              steps={timeline({
                kind,
                interestAt: ready.extras.interestAt,
                quoteAt: ready.extras.quoteAt,
                quoteTotal: ready.extras.quoteTotal,
                scheduledStart: job.scheduledStart,
                scheduledEnd: job.scheduledEnd,
                startedAt: job.startedAt,
                completedAt: job.completedAt,
                cashAmount: ready.extras.cashAmount,
              })}
            />

            {job.cancellationPending ? (
              <View style={[styles.note, { backgroundColor: colors.chip.wait.bg }]}>
                <Text style={styles.noteHead}>{t('myjobs.cancelPendingTitle')}</Text>
                <Text style={styles.noteBody}>{t(ready.extras.cancelRequestId ? 'myjobs.cancelPendingBody' : 'myjobs.cancelPendingByCustomerBody')}</Text>
                {ready.extras.cancelRequestId ? (
                  <Pressable accessibilityRole="button" onPress={() => confirmWithdraw(ready.extras.cancelRequestId ?? '')} disabled={busy} style={styles.withdraw}>
                    <Text style={styles.withdrawText}>{t('myjobs.withdraw')}</Text>
                  </Pressable>
                ) : null}
              </View>
            ) : null}

            {canReport(kind) ? (
              <View style={styles.reportRow}>
                <Pressable accessibilityRole="button" onPress={() => router.push(reportHref(job.id))} style={[styles.reportBtn, styles.outline]}>
                  <Text style={[styles.reportText, { color: colors.green }]}>{t('myjobs.reportProblem')}</Text>
                </Pressable>
                <Pressable accessibilityRole="button" onPress={() => router.push(reportHref(job.id, 'unsafe'))} style={[styles.reportBtn, { backgroundColor: colors.chip.declined.bg }]}>
                  <Text style={[styles.reportText, { color: colors.chip.declined.fg }]}>{t('myjobs.feelUnsafe')}</Text>
                </Pressable>
              </View>
            ) : null}

            {canRequestCancellation(kind, job.cancellationPending) ? (
              <Pressable accessibilityRole="button" onPress={() => router.push(cancelHref(job.id))} style={styles.cancelBtn}>
                <Text style={styles.cancelBtnText}>{t('myjobs.requestCancellation')}</Text>
              </Pressable>
            ) : null}

            {error ? <FieldError>{error}</FieldError> : null}
            {error && resend && (kind === 'scheduled' || kind === 'in_progress') ? (
              <Pressable accessibilityRole="button" onPress={resend} disabled={busy} style={[styles.reportBtn, styles.outline, { flex: 0 }]}>
                <Text style={[styles.reportText, { color: colors.green }]}>{t('common.retry')}</Text>
              </Pressable>
            ) : null}
          </Scroll>

          <BottomBar hideArrow soft={soft} label={label} onPress={onMain} loading={busy} disabled={action === 'waiting' || waitsForStaff(job.cancellationPending, ready.extras.cancelRequestId, action)} />
        </KeyboardAvoidingView>
      ) : null}
    </View>
  );
}

function Message({ title, body, children }: { title: string; body: string; children: React.ReactNode }) {
  return (
    <View style={styles.message}>
      <Text style={styles.messageTitle}>{title}</Text>
      <Text style={styles.messageBody}>{body}</Text>
      {children}
    </View>
  );
}

const styles = StyleSheet.create({
  etaBanner: { backgroundColor: '#E0E7F0', borderRadius: 14, padding: 14, gap: 4 },
  etaBannerText: { fontFamily: fontFamily.semibold, fontSize: 13.5, lineHeight: 19, color: '#0B3A73' },
  etaBannerLink: { fontFamily: fontFamily.extrabold, fontSize: 14, color: colors.green },
  root: { flex: 1, backgroundColor: colors.background },
  top: { flexDirection: 'row', alignItems: 'center', gap: 12, paddingHorizontal: 20, paddingBottom: 12 },
  back: { width: 44, height: 44, borderRadius: 22, backgroundColor: '#fff', alignItems: 'center', justifyContent: 'center' },
  topTitle: { flex: 1, textAlign: 'center', fontFamily: fontFamily.extrabold, fontSize: 18, color: colors.ink },
  content: { paddingHorizontal: 20, paddingTop: 2, paddingBottom: 24, gap: 12 },
  card: { backgroundColor: '#fff', borderRadius: 20, padding: 16, gap: 10 },
  cardTop: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  price: { fontFamily: fontFamily.extrabold, fontSize: 13, color: colors.green },
  titleRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8 },
  title: { flex: 1, fontFamily: fontFamily.extrabold, fontSize: 18, color: colors.ink },
  detailsLink: { flexDirection: 'row', alignItems: 'center', gap: 2 },
  detailsText: { fontFamily: fontFamily.bold, fontSize: 12, color: colors.green },
  genericAvatar: { width: 32, height: 32, borderRadius: 16, backgroundColor: '#D6DFEB', alignItems: 'center', justifyContent: 'center' },
  who: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  whoText: { flex: 1, fontFamily: fontFamily.bold, fontSize: 13, color: colors.ink },
  call: { height: 44, paddingHorizontal: 14, borderRadius: 12, backgroundColor: '#fff', borderWidth: 2, borderColor: colors.green, flexDirection: 'row', alignItems: 'center', gap: 6 },
  callText: { fontFamily: fontFamily.extrabold, fontSize: 14, color: colors.greenDark },
  note: { backgroundColor: colors.mint, borderRadius: 20, paddingVertical: 14, paddingHorizontal: 16, gap: 4 },
  noteHead: { fontFamily: fontFamily.extrabold, fontSize: 15, color: colors.ink },
  noteBody: { fontFamily: fontFamily.regular, fontSize: 13, lineHeight: 20, color: colors.ink },
  billCard: { backgroundColor: '#fff', borderRadius: 20, paddingVertical: 14, paddingHorizontal: 16, gap: 8 },
  reportRow: { flexDirection: 'row', gap: 8 },
  overdueRow: { flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 6 },
  // minHeight, not height: on a large system font "Report a problem" wraps to two lines and must not be clipped.
  reportBtn: { flex: 1, minHeight: 44, borderRadius: 12, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 8, paddingVertical: 8 },
  outline: { borderWidth: 2, borderColor: colors.green },
  reportText: { fontFamily: fontFamily.extrabold, fontSize: 13, textAlign: 'center' },
  withdraw: { alignSelf: 'flex-start', height: 44, paddingHorizontal: 14, borderRadius: 12, backgroundColor: '#fff', alignItems: 'center', justifyContent: 'center', marginTop: 6 },
  withdrawText: { fontFamily: fontFamily.extrabold, fontSize: 13, color: colors.greenDark },
  cancelBtn: { height: 48, borderRadius: 14, borderWidth: 2, borderColor: colors.green, backgroundColor: '#fff', alignItems: 'center', justifyContent: 'center' },
  cancelBtnText: { fontFamily: fontFamily.extrabold, fontSize: 14, color: colors.green },
  message: { margin: 20, backgroundColor: colors.mint, borderRadius: 18, padding: 16, gap: 10 },
  messageTitle: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.greenDark },
  messageBody: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.muted },
});
