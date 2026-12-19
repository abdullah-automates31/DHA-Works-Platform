import { StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { t } from '@/i18n';
import { useOffline } from '@/lib/network';
import { colors } from '@/theme';

// The offline bar (worker-app audit, 18 Dec): a thin bar at the top of every screen while the phone has no internet. It goes
// away by itself when the connection is back, and the screen in front reloads then (lib/network.ts). Touches pass through it.
export function OfflineBanner() {
  const insets = useSafeAreaInsets();
  const offline = useOffline();
  if (!offline) return null;
  return (
    <View pointerEvents="none" style={[styles.wrap, { paddingTop: insets.top + 6 }]}>
      <Text accessibilityRole="alert" accessibilityLiveRegion="polite" style={styles.text}>
        {t('offline.banner')}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    zIndex: 90,
    elevation: 90,
    paddingBottom: 8,
    paddingHorizontal: 16,
    backgroundColor: colors.chip.declined.fg,
  },
  text: { color: '#FFFFFF', fontSize: 14, fontWeight: '600', textAlign: 'center' },
});
