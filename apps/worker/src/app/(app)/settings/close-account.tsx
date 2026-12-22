import { useCallback, useEffect, useState } from 'react';
import { Alert, KeyboardAvoidingView, StyleSheet, Text, TextInput, View } from 'react-native';

import { PrimaryButton } from '@/components/AuthForm';
import { Notice, SectionTitle, SettingsTop, settingsStyles } from '@/components/SettingsParts';
import { Scroll } from '@/components/Scroll';
import { dateText } from '@/features/myreports/rules';
import { parseRequests } from '@/features/settings/requests';
import { closureState, REASON_MAX, reasonState, sendClosureRequest, withdrawClosureRequest, type ClosureClient, type ClosureState } from '@/features/settings/closure';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { showToast } from '@/lib/toast';
import { useActionLock } from '@/lib/useActionLock';
import { colors, fontFamily } from '@/theme';

const client: ClosureClient = {
  submit: (reason) => supabase.rpc('submit_deactivation_request', { p_reason: reason }),
  withdraw: () => supabase.rpc('withdraw_deactivation_request'),
};

// Settings > Close my account (migration 0090). The worker asks; DHA staff check jobs, dues and payments, then approve or decline.
// Until DHA approves, nothing changes: the account works as usual and the request can be withdrawn.
export default function CloseAccountScreen() {
  const [state, setState] = useState<ClosureState | null>(null);
  const [failed, setFailed] = useState(false);
  const [reason, setReason] = useState('');
  const { busy: sending, run } = useActionLock();
  const { busy: withdrawing, run: runWithdraw } = useActionLock();
  const [error, setError] = useState<string | null>(null);

  const read = useCallback(async (): Promise<ClosureState | null> => {
    const { data, error: loadError } = await supabase.rpc('my_requests', { p_limit: 30 });
    return loadError ? null : closureState(parseRequests(data));
  }, []);

  const load = useCallback(async () => {
    const next = await read();
    setFailed(next === null);
    if (next !== null) setState(next);
  }, [read]);

  useEffect(() => {
    let active = true;
    void read().then((next) => {
      if (!active) return;
      setFailed(next === null);
      if (next !== null) setState(next);
    });
    return () => {
      active = false;
    };
  }, [read]);

  const canSend = reasonState(reason).ok && !sending;

  async function onSend() {
    if (!canSend) return;
    await run(async () => {
      setError(null);
      const result = await sendClosureRequest(client, reason);
      if (!result.ok) {
        setError(t(result.key));
        if (result.key === 'closure.errOpen') void load();
        return;
      }
      setReason('');
      showToast(t('closure.sent'));
      await load();
    });
  }

  function confirmWithdraw() {
    if (withdrawing) return;
    Alert.alert(t('closure.withdrawTitle'), t('closure.withdrawBody'), [
      { text: t('settings.cancel'), style: 'cancel' },
      {
        text: t('closure.withdrawConfirm'),
        onPress: () => {
          void runWithdraw(async () => {
            setError(null);
            const result = await withdrawClosureRequest(client);
            if (!result.ok) setError(t(result.key));
            else showToast(t('closure.withdrawn'));
            await load();
          });
        },
      },
    ]);
  }

  return (
    <View style={settingsStyles.root}>
      <SettingsTop title={t('closure.title')} />
      <KeyboardAvoidingView style={{ flex: 1 }} behavior="padding">
        <Scroll contentContainerStyle={settingsStyles.content} keyboardShouldPersistTaps="handled">
          {failed && state === null ? (
            <View style={styles.errorBox}>
              <Text style={styles.errorTitle}>{t('closure.loadFailedTitle')}</Text>
              <Text style={settingsStyles.body}>{t('closure.loadFailedBody')}</Text>
              <PrimaryButton label={t('common.retry')} onPress={() => void load()} showArrow={false} />
            </View>
          ) : null}

          {state !== null ? (
            <>
              <Text style={settingsStyles.body}>{t('closure.intro')}</Text>
              <View style={styles.box}>
                <Text style={styles.boxTitle}>{t('closure.beforeTitle')}</Text>
                <Text style={styles.boxLine}>• {t('closure.beforeJobs')}</Text>
                <Text style={styles.boxLine}>• {t('closure.beforeDues')}</Text>
                <Text style={styles.boxLine}>• {t('closure.beforeReports')}</Text>
              </View>

              {state.kind === 'waiting' ? (
                <>
                  <View style={styles.waiting}>
                    <Text style={styles.waitingTitle}>{t('closure.waitingTitle')}</Text>
                    <Text style={styles.waitingBody}>{t('closure.waitingBody', { date: dateText(state.since) })}</Text>
                    {state.reason ? (
                      <>
                        <Text style={styles.reasonLabel}>{t('closure.yourReason')}</Text>
                        <Text style={styles.reasonText}>{state.reason}</Text>
                      </>
                    ) : null}
                  </View>
                  {error ? <Notice kind="error">{error}</Notice> : null}
                  <PrimaryButton label={t('closure.withdraw')} onPress={confirmWithdraw} loading={withdrawing} showArrow={false} />
                </>
              ) : (
                <>
                  {state.kind === 'declined' ? (
                    <View style={styles.declined}>
                      <Text style={styles.declinedTitle}>{t('closure.declinedTitle')}</Text>
                      <Text style={styles.declinedBody}>{state.reply ? t('closure.declinedBody', { reply: state.reply }) : t('closure.declinedNoReason')}</Text>
                      <Text style={styles.declinedBody}>{t('closure.declinedAgain')}</Text>
                    </View>
                  ) : null}
                  {state.kind === 'withdrawn' ? <Text style={settingsStyles.body}>{t('closure.withdrawnNote')}</Text> : null}

                  <SectionTitle>{t('closure.reasonLabel')}</SectionTitle>
                  <TextInput
                    accessibilityLabel={t('closure.reasonLabel')}
                    value={reason}
                    onChangeText={(v) => {
                      setReason(v.slice(0, REASON_MAX));
                      setError(null);
                    }}
                    placeholder={t('closure.reasonPlaceholder')}
                    placeholderTextColor="#7A8794"
                    multiline
                    textAlignVertical="top"
                    maxLength={REASON_MAX}
                    editable={!sending}
                    style={styles.area}
                  />
                  <Text style={styles.counter}>
                    {reasonState(reason).length}/{REASON_MAX}
                  </Text>
                  {error ? <Notice kind="error">{error}</Notice> : null}
                  <PrimaryButton label={sending ? t('closure.sending') : t('closure.send')} onPress={() => void onSend()} loading={sending} disabled={!canSend} showArrow={false} />
                </>
              )}
            </>
          ) : null}
        </Scroll>
      </KeyboardAvoidingView>
    </View>
  );
}

const styles = StyleSheet.create({
  box: { backgroundColor: colors.mint, borderRadius: 16, padding: 14, gap: 4 },
  boxTitle: { fontFamily: fontFamily.extrabold, fontSize: 14, color: colors.greenDark },
  boxLine: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.ink },
  waiting: { backgroundColor: colors.chip.wait.bg, borderRadius: 16, padding: 14, gap: 6 },
  waitingTitle: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.chip.wait.fg },
  waitingBody: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.ink },
  reasonLabel: { fontFamily: fontFamily.extrabold, fontSize: 12, color: colors.muted, marginTop: 4 },
  reasonText: { fontFamily: fontFamily.semibold, fontSize: 14, color: colors.ink },
  declined: { backgroundColor: colors.chip.declined.bg, borderRadius: 16, padding: 14, gap: 4 },
  declinedTitle: { fontFamily: fontFamily.extrabold, fontSize: 15, color: colors.chip.declined.fg },
  declinedBody: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.ink },
  area: { backgroundColor: '#fff', borderRadius: 16, minHeight: 110, padding: 14, fontFamily: fontFamily.semibold, fontSize: 15, color: colors.ink },
  counter: { fontFamily: fontFamily.semibold, fontSize: 12, color: colors.muted, textAlign: 'right' },
  errorBox: { backgroundColor: colors.mint, borderRadius: 18, padding: 16, gap: 10 },
  errorTitle: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.greenDark },
});
