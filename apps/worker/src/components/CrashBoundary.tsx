import Constants from 'expo-constants';
import { Component, type ErrorInfo, type ReactNode } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { crashTestAllowed } from '@/features/crash/rules';
import { t } from '@/i18n';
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
    <View style={[styles.root, { paddingTop: insets.top + 24, paddingBottom: insets.bottom + 24 }]}>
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
      {showDetail ? (
        <ScrollView style={styles.detail}>
          <Text style={styles.detailText} selectable>
            {String(error?.message ?? error)}
          </Text>
        </ScrollView>
      ) : null}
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
  root: { flex: 1, backgroundColor: colors.background, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 28, gap: 14 },
  badge: { width: 64, height: 64, borderRadius: 32, backgroundColor: colors.chip.declined.bg, alignItems: 'center', justifyContent: 'center' },
  badgeText: { fontSize: 32, fontWeight: '800', color: colors.chip.declined.fg },
  title: { fontSize: 22, fontWeight: '800', color: colors.ink, textAlign: 'center' },
  body: { fontSize: 16, lineHeight: 23, color: colors.muted, textAlign: 'center' },
  button: { marginTop: 8, backgroundColor: colors.green, borderRadius: 16, paddingVertical: 15, paddingHorizontal: 36, minWidth: 200, alignItems: 'center' },
  buttonText: { color: '#fff', fontSize: 17, fontWeight: '700' },
  hint: { fontSize: 13, lineHeight: 19, color: colors.muted, textAlign: 'center' },
  detail: { maxHeight: 140, alignSelf: 'stretch', marginTop: 8, backgroundColor: colors.surface, borderRadius: 12, padding: 12 },
  detailText: { fontSize: 12, color: colors.ink, fontFamily: 'monospace' },
});
