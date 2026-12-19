import { useRouter } from 'expo-router';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import Svg, { Defs, LinearGradient, Path, Rect, Stop } from 'react-native-svg';

import { AppText } from '@/components/AppText';
import { Crest } from '@/components/Crest';
import { Scroll } from '@/components/Scroll';
import { backAction, HOME_HREF } from '@/features/notfound/rules';
import { t } from '@/i18n';
import { colors, fontFamily } from '@/theme';

// The 404 screen (owner's design, 19 Dec 2026): crest and wordmark, a big navy "404" with a house inside the zero, a short
// explanation, Go to Home and Go Back, and the DHA Works footer. It says nothing about what exists or why a page is missing.
const NAVY = colors.green;
const SKY = '#E6EFFB';
const ACCENT = '#C96A1B';

const HOUSE_FILLED =
  'M12 3.2 3 10.6c-.4.3-.2.9.3.9H5v8.1c0 .5.4.9.9.9h3.5v-5.4c0-.5.4-.9.9-.9h3.4c.5 0 .9.4.9.9v5.4h3.5c.5 0 .9-.4.9-.9v-8.1h1.7c.5 0 .7-.6.3-.9L12 3.2Z';

function House({ size, color }: { size: number; color: string }) {
  return (
    <Svg width={size} height={size} viewBox="0 0 24 24" fill={color}>
      <Path d={HOUSE_FILLED} />
    </Svg>
  );
}

function BackArrow({ size = 20, color = NAVY }: { size?: number; color?: string }) {
  return (
    <Svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke={color} strokeWidth={2.4} strokeLinecap="round" strokeLinejoin="round">
      <Path d="M20 12H5" />
      <Path d="m11 6-6 6 6 6" />
    </Svg>
  );
}

function ButtonGradient() {
  return (
    <Svg style={StyleSheet.absoluteFill} viewBox="0 0 1 1" preserveAspectRatio="none" pointerEvents="none">
      <Defs>
        <LinearGradient id="nfGrad" x1="0" y1="0" x2="1" y2="0.2">
          <Stop offset="0" stopColor="#1D5FB0" />
          <Stop offset="0.58" stopColor="#0B3A73" />
          <Stop offset="1" stopColor="#072A55" />
        </LinearGradient>
      </Defs>
      <Rect x="0" y="0" width="1" height="1" fill="url(#nfGrad)" />
    </Svg>
  );
}

export function NotFoundScreen() {
  const router = useRouter();
  const insets = useSafeAreaInsets();

  function goHome() {
    router.replace(HOME_HREF);
  }
  function goBack() {
    if (backAction(router.canGoBack()) === 'back') router.back();
    else goHome();
  }

  return (
    <View style={styles.root}>
      <View style={styles.circleTop} pointerEvents="none" />
      <View style={styles.circleBottomA} pointerEvents="none" />
      <View style={styles.circleBottomB} pointerEvents="none" />
      <Scroll
        contentContainerStyle={[styles.content, { paddingTop: insets.top + 36, paddingBottom: 20 }]}
        bounces={false}
        showsVerticalScrollIndicator={false}
      >
        <View style={styles.brand}>
          <Crest size={52} />
          <View style={styles.brandRule} />
          <AppText style={styles.brandName} color={NAVY}>
            {t('app.name')}
          </AppText>
        </View>

        <View style={styles.middle}>
          <View style={styles.code} accessible accessibilityLabel={t('notFound.codeLabel')} importantForAccessibility="yes">
            <Text style={styles.digit} allowFontScaling={false} importantForAccessibility="no">
              4
            </Text>
            <View style={styles.zero} importantForAccessibility="no-hide-descendants">
              <House size={38} color="#FFFFFF" />
            </View>
            <Text style={styles.digit} allowFontScaling={false} importantForAccessibility="no">
              4
            </Text>
          </View>
          <AppText accessibilityRole="header" style={styles.title} color={NAVY}>
            {t('notFound.title')}
          </AppText>
          <AppText style={styles.body} color={colors.muted}>
            {t('notFound.body')}
          </AppText>

          <View style={styles.actions}>
            <Pressable accessibilityRole="button" onPress={goHome} style={({ pressed }) => [styles.btn, styles.primary, pressed && styles.dim]}>
              <ButtonGradient />
              <View style={styles.btnContent}>
                <House size={20} color="#FFFFFF" />
                <Text style={[styles.btnText, { color: '#FFFFFF' }]}>{t('notFound.goHome')}</Text>
              </View>
            </Pressable>
            <Pressable accessibilityRole="button" onPress={goBack} style={({ pressed }) => [styles.btn, styles.secondary, pressed && styles.dim]}>
              <BackArrow />
              <Text style={[styles.btnText, { color: NAVY }]}>{t('notFound.goBack')}</Text>
            </Pressable>
          </View>
        </View>

        <View style={styles.footer}>
          <View style={styles.footerLine} />
          <Text style={styles.footerText}>
            {t('notFound.footer')} <Text style={{ color: ACCENT, fontFamily: fontFamily.extrabold }}>•</Text> {t('notFound.footerPlace')}
          </Text>
          <View style={styles.footerLine} />
        </View>
      </Scroll>
    </View>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: '#FFFFFF', overflow: 'hidden' },
  circleTop: { position: 'absolute', width: 240, height: 240, borderRadius: 120, top: -90, left: -70, backgroundColor: SKY },
  circleBottomA: { position: 'absolute', width: 300, height: 300, borderRadius: 150, right: -120, bottom: -130, backgroundColor: SKY },
  circleBottomB: { position: 'absolute', width: 220, height: 220, borderRadius: 110, right: 40, bottom: -120, backgroundColor: '#D9E7F8', opacity: 0.7 },
  content: { flexGrow: 1, paddingHorizontal: 28, alignItems: 'center' },
  brand: { flexDirection: 'row', alignItems: 'center', gap: 14 },
  brandRule: { width: 1.5, height: 38, backgroundColor: NAVY, opacity: 0.85 },
  brandName: { fontFamily: fontFamily.bold, fontSize: 22, letterSpacing: -0.2 },
  middle: { flex: 1, width: '100%', alignItems: 'center', justifyContent: 'center', paddingVertical: 32 },
  code: { flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 4 },
  digit: { fontFamily: fontFamily.extrabold, fontSize: 96, lineHeight: 110, letterSpacing: -2, color: NAVY, includeFontPadding: false },
  zero: { width: 76, height: 72, borderRadius: 38, backgroundColor: NAVY, alignItems: 'center', justifyContent: 'center' },
  title: { marginTop: 20, fontFamily: fontFamily.extrabold, fontSize: 24, lineHeight: 30, letterSpacing: -0.4, textAlign: 'center' },
  body: { marginTop: 12, maxWidth: 320, fontFamily: fontFamily.medium, fontSize: 14, lineHeight: 21, textAlign: 'center' },
  actions: { width: '100%', marginTop: 30, gap: 14 },
  btn: { height: 54, borderRadius: 27, flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 10, overflow: 'hidden' },
  primary: { elevation: 3, shadowColor: NAVY, shadowOpacity: 0.22, shadowRadius: 8, shadowOffset: { width: 0, height: 4 } },
  secondary: { backgroundColor: '#FFFFFF', borderWidth: 2, borderColor: NAVY },
  btnContent: { flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: 10, zIndex: 1 },
  btnText: { fontFamily: fontFamily.bold, fontSize: 15 },
  dim: { opacity: 0.85 },
  footer: { width: '100%', flexDirection: 'row', alignItems: 'center', gap: 12 },
  footerLine: { flex: 1, height: 1, backgroundColor: '#CFDBEA' },
  footerText: { fontFamily: fontFamily.medium, fontSize: 12, color: colors.muted },
});
