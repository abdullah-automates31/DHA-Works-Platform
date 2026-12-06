import { StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { AppText } from '@/components/AppText';
import { PrimaryButton, TextLink } from '@/components/AuthForm';
import { Crest } from '@/components/Crest';
import { maskPhone } from '@/features/auth/validation';
import { t } from '@/i18n';
import { useAuth } from '@/lib/auth';
import { supabase } from '@/lib/supabase';
import { colors, fontFamily } from '@/theme';

// Stand-in for screens that are not designed or built yet. Wording is ours (docs/OPEN-QUESTIONS.md).
// It always offers sign out, so nobody is ever stuck on a screen with no way out.
// variant "attention" is for a screen that asks the worker to DO something (visit DHA HQ): a green header with a gold
// "Action needed" tag and the staff's reason in a bold gold-edged card, so it cannot be mistaken for a waiting screen.
export function TempScreen({
  title,
  body,
  reason,
  reasonLabel,
  action,
  noSignOut,
  variant = 'plain',
}: {
  title: string;
  body: string;
  reason?: string | null;
  reasonLabel?: string;
  action?: { label: string; onPress: () => void; loading?: boolean };
  noSignOut?: boolean;
  variant?: 'plain' | 'attention';
}) {
  const insets = useSafeAreaInsets();
  const { session } = useAuth();
  const phone = session?.user.phone ?? '';
  const signedInAs = (
    <AppText variant="caption" color={colors.signIn.footnote} style={styles.center}>
      {t('temp.signedInAs', { phone: phone ? maskPhone(phone) : '' })}
    </AppText>
  );
  const buttons = (
    <View style={styles.buttons}>
      {action ? <PrimaryButton label={action.label} onPress={action.onPress} loading={action.loading} showArrow={false} /> : null}
      {noSignOut ? null : <TextLink label={t('temp.signOut')} onPress={() => void supabase.auth.signOut()} />}
    </View>
  );

  if (variant === 'attention') {
    return (
      <View style={[styles.attRoot, { paddingBottom: insets.bottom + 24 }]}>
        <View style={[styles.hero, { paddingTop: insets.top + 28 }]}>
          <View style={styles.ring}>
            <View style={styles.crestDisc}>
              <Crest size={84} />
            </View>
          </View>
          <View style={styles.tag}>
            <Text style={styles.tagText}>{t('temp.status.actionNeeded').toUpperCase()}</Text>
          </View>
          <Text style={styles.heroTitle} accessibilityRole="header">
            {title}
          </Text>
          <Text style={styles.heroBody}>{body}</Text>
        </View>
        <View style={styles.attBody}>
          {reason ? (
            <View style={styles.attReason}>
              <Text style={styles.attReasonLabel}>{reasonLabel}</Text>
              <Text style={styles.attReasonText}>{reason}</Text>
            </View>
          ) : null}
          {signedInAs}
        </View>
        <View style={styles.attButtons}>{buttons}</View>
      </View>
    );
  }

  return (
    <View style={[styles.root, { paddingTop: insets.top, paddingBottom: insets.bottom + 24 }]}>
      <Crest size={96} />
      <AppText variant="h2" color={colors.greenDark} style={styles.center}>
        {title}
      </AppText>
      <AppText variant="small" color={colors.signIn.fieldText} style={styles.center}>
        {body}
      </AppText>
      {reason ? (
        <View style={styles.reason}>
          <AppText variant="caption" color={colors.muted}>
            {reasonLabel}
          </AppText>
          <AppText variant="bodyBold" color={colors.ink}>
            {reason}
          </AppText>
        </View>
      ) : null}
      {signedInAs}
      {buttons}
    </View>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, alignItems: 'center', justifyContent: 'center', gap: 12, paddingHorizontal: 26 },
  center: { textAlign: 'center' },
  reason: { alignSelf: 'stretch', backgroundColor: colors.mint, borderRadius: 14, padding: 14, gap: 4 },
  buttons: { alignSelf: 'stretch', gap: 16, marginTop: 12 },
  // attention variant
  attRoot: { flex: 1, backgroundColor: colors.background },
  hero: {
    backgroundColor: colors.signIn.hero,
    alignItems: 'center',
    gap: 12,
    paddingHorizontal: 26,
    paddingBottom: 32,
    borderBottomLeftRadius: 32,
    borderBottomRightRadius: 32,
  },
  ring: { width: 124, height: 124, borderRadius: 62, borderWidth: 3, borderColor: colors.gold, alignItems: 'center', justifyContent: 'center' },
  crestDisc: { width: 108, height: 108, borderRadius: 54, backgroundColor: '#fff', alignItems: 'center', justifyContent: 'center' },
  tag: { backgroundColor: colors.gold, borderRadius: 999, paddingVertical: 5, paddingHorizontal: 14 },
  tagText: { fontFamily: fontFamily.extrabold, fontSize: 12, letterSpacing: 1, color: colors.greenDark },
  heroTitle: { fontFamily: fontFamily.extrabold, fontSize: 28, lineHeight: 33, letterSpacing: -0.3, color: '#fff', textAlign: 'center' },
  heroBody: { fontFamily: fontFamily.medium, fontSize: 15, lineHeight: 22, color: colors.signIn.heroBody, textAlign: 'center' },
  attBody: { flex: 1, paddingHorizontal: 20, paddingTop: 22, gap: 18, justifyContent: 'flex-start' },
  attReason: {
    backgroundColor: '#FBEFC6',
    borderRadius: 18,
    borderLeftWidth: 6,
    borderLeftColor: colors.gold,
    paddingVertical: 18,
    paddingHorizontal: 18,
    gap: 6,
  },
  attReasonLabel: { fontFamily: fontFamily.bold, fontSize: 13, color: '#5C4300' },
  attReasonText: { fontFamily: fontFamily.extrabold, fontSize: 21, lineHeight: 27, color: colors.ink },
  attButtons: { paddingHorizontal: 20 },
});
