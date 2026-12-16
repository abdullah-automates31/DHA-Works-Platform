import { StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import Svg, { Defs, LinearGradient, Rect, Stop } from 'react-native-svg';

import { t } from '@/i18n';
import { colors, fontFamily } from '@/theme';

import { Crest } from './Crest';
import { CashIcon, PinIcon, ShieldCheckIcon } from './icons';

// Navy top block of the sign-in screen (W01): crest, brand, headline, body and three chips.
// Values come from worker/screens/Main.dc.html; the mock's 54px top padding includes a ~40px status bar,
// so the real safe-area inset replaces that part.
// Soft diagonal gradient behind the hero (react-native-svg, so no extra native module).
function HeroGradient() {
  return (
    <Svg style={StyleSheet.absoluteFill} viewBox="0 0 1 1" preserveAspectRatio="none" pointerEvents="none">
      <Defs>
        <LinearGradient id="heroGrad" x1="1" y1="0" x2="0" y2="1">
          <Stop offset="0" stopColor="#2D6FB8" />
          <Stop offset="0.5" stopColor="#0F4686" />
          <Stop offset="1" stopColor="#072A55" />
        </LinearGradient>
      </Defs>
      <Rect x="0" y="0" width="1" height="1" fill="url(#heroGrad)" />
    </Svg>
  );
}

export function AuthHero({ compact = false }: { compact?: boolean }) {
  const insets = useSafeAreaInsets();
  const chips = [
    { Icon: CashIcon, label: t('auth.chipPrice') },
    { Icon: ShieldCheckIcon, label: t('auth.chipVerified') },
    { Icon: PinIcon, label: t('auth.chipPhases') },
  ];

  const brandRow = (
    <View style={styles.brandRow}>
      <Crest size={54} />
      <View>
        <Text style={styles.brand}>
          DHA Works
        </Text>
        <Text style={styles.brandSub}>{t('auth.brandSub')}</Text>
      </View>
    </View>
  );

  // Keyboard open: only the brand row, so the form below stays on screen.
  if (compact) {
    return (
      <View style={[styles.hero, { paddingTop: insets.top + 10, paddingBottom: 16 }]}>
        <HeroGradient />
        <View style={styles.ring} />
        {brandRow}
      </View>
    );
  }

  return (
    <View style={[styles.hero, { paddingTop: insets.top + 14, minHeight: 328 + insets.top }]}>
      <HeroGradient />
      <View style={styles.ring} />
      {brandRow}
      <Text style={styles.headline}>
        {t('auth.headlineLead')}
        <Text style={styles.gold}>{t('auth.headlineAccent')}</Text>
      </Text>
      <Text style={styles.body}>{t('auth.heroBody')}</Text>
      <View style={styles.chips}>
        {chips.map(({ Icon, label }) => (
          <View key={label} style={styles.chip}>
            <Icon size={15} color={colors.goldOnDark} strokeWidth={2.3} />
            <Text style={styles.chipText}>{label}</Text>
          </View>
        ))}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  hero: {
    backgroundColor: colors.signIn.hero,
    borderBottomLeftRadius: 36,
    borderBottomRightRadius: 36,
    paddingHorizontal: 28,
    overflow: 'hidden',
  },
  ring: {
    position: 'absolute',
    right: -90,
    top: -120,
    width: 320,
    height: 320,
    borderRadius: 160,
    borderWidth: 1.5,
    borderColor: colors.signIn.heroRing,
  },
  brandRow: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  // One colour for the whole wordmark: sky blue "Works" sat on the lightest part of the gradient (#2D6FB8, about 3:1) and blended in (owner, 16 Dec); white is 5 to 6.5:1 there.
  brand: { fontFamily: fontFamily.extrabold, fontSize: 18, lineHeight: 20, letterSpacing: -0.18, color: '#fff' },
  gold: { color: colors.goldOnDark },
  brandSub: { fontFamily: fontFamily.semibold, fontSize: 11.5, color: colors.signIn.heroSubtitle, marginTop: 3 },
  headline: {
    marginTop: 32,
    fontFamily: fontFamily.extraboldItalic,
    fontSize: 32,
    lineHeight: 36,
    letterSpacing: -0.4,
    color: '#fff',
  },
  body: {
    marginTop: 12,
    fontFamily: fontFamily.regularItalic,
    fontSize: 14.5,
    lineHeight: 22,
    color: colors.signIn.heroBody,
  },
  // The chips sit under the text (not pinned to the bottom) and wrap onto a second row when they do not fit, so a large
  // phone font never cuts a label ("Your ..."; Moto at font 1.3, 16 Dec). The hero grows with them (minHeight, not height).
  chips: {
    marginTop: 'auto',
    paddingTop: 18,
    paddingBottom: 22,
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: 6,
  },
  chip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    minHeight: 34,
    paddingVertical: 6,
    paddingHorizontal: 10,
    borderRadius: 17,
    backgroundColor: colors.signIn.chipBg,
    borderWidth: 1,
    borderColor: colors.signIn.chipBorder,
  },
  chipText: { fontFamily: fontFamily.bold, fontSize: 11.5, color: '#fff' },
});
