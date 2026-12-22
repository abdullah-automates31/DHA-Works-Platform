import Constants from 'expo-constants';
import { Component, useState, type ErrorInfo, type ReactNode } from 'react';
import { KeyboardAvoidingView, Platform, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { CRASH_NOTE_MAX, crashTestAllowed, sendCrashReport, type CrashSendResult } from '@/features/crash/rules';
import { SUPPORT_EMAIL } from '@/features/dues/rules';
import { t } from '@/i18n';
import { reportError } from '@/lib/errorLog';
import { supabase } from '@/lib/supabase';
import { useActionLock } from '@/lib/useActionLock';
import { colors } from '@/theme';

// The app-wide error screen (production-readiness audit, 3 Dec). A crash inside any screen used to leave a white screen;
// now the worker sees "Something went wrong" and a Restart button. Restart mounts the whole app again (sign-in is kept,
// because the session is stored on the phone). Crashes in Android's own code still close the app: JavaScript cannot catch them.
//
// Plain system text and colours only: this screen must work even when the cause of the crash is the theme or the fonts.

type State = { error: Error | null; generation: number };

export class CrashBoundary extends Component<{ children: ReactNode }, State> {
  state: State = { error: null, generation: 0 };

  static getDerivedStateFromError(error: Error): Partial<State> {
    return { error };
  }

  componentDidCatch(error: Error, info: ErrorInfo) {
    console.error('[CrashBoundary]', error, info.componentStack);
    reportError(error, 'render', info.componentStack); // to our own database (0126), whether or not the worker taps Report
  }

  restart = () => {
    this.setState((s) => ({ error: null, generation: s.generation + 1 }));
  };

  render() {
    if (this.state.error) return <CrashScreen error={this.state.error} onRestart={this.restart} />;
    // A new key on Restart throws away every screen's state and starts the app from the top.
    return <View key={this.state.generation} style={{ flex: 1 }}>{this.props.children}</View>;
  }
}

function CrashScreen({ error, onRestart }: { error: Error; onRestart: () => void }) {
  const insets = useSafeAreaInsets();
  const showDetail = crashTestAllowed(Constants.expoConfig?.extra?.appVariant);
  return (
    <KeyboardAvoidingView style={styles.screen} behavior={Platform.OS === 'ios' ? 'padding' : 'height'}>
      <ScrollView
        style={styles.screen}
        contentContainerStyle={[styles.root, { flexGrow: 1, paddingTop: insets.top + 24, paddingBottom: insets.bottom + 24 }]}
        keyboardShouldPersistTaps="handled"
      >
      <View style={styles.badge}>
        <Text style={styles.badgeText}>!</Text>
      </View>
      <Text style={styles.title} accessibilityRole="header">
        {t('crash.title')}
      </Text>
      <Text style={styles.body}>{t('crash.body')}</Text>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={t('crash.restart')}
        onPress={onRestart}
        style={({ pressed }) => [styles.button, pressed && { opacity: 0.85 }]}
      >
        <Text style={styles.buttonText}>{t('crash.restart')}</Text>
      </Pressable>
      <Text style={styles.hint}>{t('crash.hint')}</Text>
      <ReportProblem error={error} />
      {showDetail ? (
        <ScrollView style={styles.detail} nestedScrollEnabled>
          <Text style={styles.detailText} selectable>
            {String(error?.message ?? error)}
          </Text>
        </ScrollView>
      ) : null}
      </ScrollView>
    </KeyboardAvoidingView>
  );
}

// "Report this problem" (owner, 16 Dec): the worker cannot reach Help and support while the app is broken, so the
// error screen sends the problem itself as a support message (submit_support_request). Staff see it under Worker
// requests in the admin portal. Signed out: the database would refuse, so the screen shows the support email instead.
function ReportProblem({ error }: { error: Error }) {
  const [open, setOpen] = useState(false);
  const [note, setNote] = useState('');
  const [state, setState] = useState<'idle' | 'sending' | CrashSendResult>('idle');
  const { run } = useActionLock();

  const send = () => run(async () => {
    setState('sending');
    const result = await sendCrashReport(
      {
        signedIn: async () => {
          const { data } = await supabase.auth.getSession();
          return Boolean(data.session);
        },
        send: (subject, body) => supabase.rpc('submit_support_request', { p_subject: subject, p_body: body }),
      },
      { note, error, version: Constants.expoConfig?.version, platform: Platform.OS },
    );
    setState(result);
  });

  if (state === 'sent') return <Text style={[styles.notice, styles.noticeOk]}>{t('crash.reportSent')}</Text>;

  if (!open) {
    return (
      <Pressable
        accessibilityRole="button"
        onPress={() => setOpen(true)}
        style={({ pressed }) => [styles.outline, pressed && { opacity: 0.85 }]}
      >
        <Text style={styles.outlineText}>{t('crash.report')}</Text>
      </Pressable>
    );
  }

  const message =
    state === 'signedOut'
      ? t('crash.reportSignedOut', { email: SUPPORT_EMAIL })
      : state === 'tooMany'
        ? t('crash.reportTooMany')
        : state === 'network' || state === 'failed'
          ? t('crash.reportFailed', { email: SUPPORT_EMAIL })
          : null;

  return (
    <View style={styles.form}>
      <TextInput
        value={note}
        onChangeText={setNote}
        placeholder={t('crash.reportNote')}
        placeholderTextColor={colors.muted}
        accessibilityLabel={t('crash.reportNote')}
        multiline
        maxLength={CRASH_NOTE_MAX}
        style={styles.input}
      />
      {message ? <Text style={styles.notice}>{message}</Text> : null}
      <Pressable
        accessibilityRole="button"
        disabled={state === 'sending' || state === 'signedOut'}
        onPress={() => void send()}
        style={({ pressed }) => [styles.button, styles.formButton, (pressed || state === 'sending') && { opacity: 0.85 }, state === 'signedOut' && { opacity: 0.5 }]}
      >
        <Text style={styles.buttonText}>{state === 'sending' ? t('crash.reportSending') : t('crash.reportSend')}</Text>
      </Pressable>
    </View>
  );
}

/** Shown instead of the app when the build has no server address or key (it could not sign in or load anything). */
export function ConfigMissing({ development }: { development: boolean }) {
  const insets = useSafeAreaInsets();
  return (
    <View style={[styles.root, { paddingTop: insets.top + 24, paddingBottom: insets.bottom + 24 }]}>
      <View style={styles.badge}>
        <Text style={styles.badgeText}>!</Text>
      </View>
      <Text style={styles.title} accessibilityRole="header">
        {t('crash.configTitle')}
      </Text>
      <Text style={styles.body}>{t('crash.configBody')}</Text>
      {development ? <Text style={styles.hint}>{t('foundation.envMissing')}</Text> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1, backgroundColor: colors.background },
  root: { flex: 1, backgroundColor: colors.background, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 28, gap: 14 },
  badge: { width: 64, height: 64, borderRadius: 32, backgroundColor: colors.chip.declined.bg, alignItems: 'center', justifyContent: 'center' },
  badgeText: { fontSize: 32, fontWeight: '800', color: colors.chip.declined.fg },
  title: { fontSize: 22, fontWeight: '800', color: colors.ink, textAlign: 'center' },
  body: { fontSize: 16, lineHeight: 23, color: colors.muted, textAlign: 'center' },
  button: { marginTop: 8, backgroundColor: colors.green, borderRadius: 16, paddingVertical: 15, paddingHorizontal: 36, minWidth: 200, alignItems: 'center' },
  buttonText: { color: '#fff', fontSize: 17, fontWeight: '700' },
  hint: { fontSize: 13, lineHeight: 19, color: colors.muted, textAlign: 'center' },
  outline: { borderWidth: 1.5, borderColor: colors.green, borderRadius: 16, paddingVertical: 13, paddingHorizontal: 28, minWidth: 200, alignItems: 'center' },
  outlineText: { color: colors.green, fontSize: 16, fontWeight: '700' },
  form: { alignSelf: 'stretch', gap: 10 },
  formButton: { marginTop: 0, alignSelf: 'center' },
  input: { minHeight: 88, maxHeight: 160, borderWidth: 1, borderColor: colors.line, borderRadius: 12, backgroundColor: colors.surface, padding: 12, fontSize: 15, color: colors.ink, textAlignVertical: 'top' },
  notice: { fontSize: 14, lineHeight: 20, color: colors.ink, textAlign: 'center' },
  noticeOk: { color: colors.green, fontWeight: '700' },
  detail: { maxHeight: 140, alignSelf: 'stretch', marginTop: 8, backgroundColor: colors.surface, borderRadius: 12, padding: 12 },
  detailText: { fontSize: 12, color: colors.ink, fontFamily: 'monospace' },
});
