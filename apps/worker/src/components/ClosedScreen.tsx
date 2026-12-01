import { useEffect, useRef, useState } from 'react';
import { Linking, ScrollView, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { AppText } from '@/components/AppText';
import { OutlineButton, PrimaryButton, TextLink } from '@/components/AuthForm';
import { Crest } from '@/components/Crest';
import { HomeIcon, MailIcon } from '@/components/icons';
import { maskPhone } from '@/features/auth/validation';
import { SUPPORT_EMAIL, supportMailLink } from '@/features/dues/rules';
import { useHelpline } from '@/features/profile/useHelpline';
import { t } from '@/i18n';
import { useAuth } from '@/lib/auth';
import { supabase } from '@/lib/supabase';
import { colors, fontFamily } from '@/theme';

// Shown when the worker's account was closed at their own request (migration 0090). It is NOT the suspended screen: nothing
// here talks about a penalty or dues. It says the records are kept and how to ask DHA to open the account again, which only
// DHA staff can do.
export function ClosedScreen({ onCheck, checking }: { onCheck: () => Promise<void>; checking: boolean }) {
  const insets = useSafeAreaInsets();
  const { session } = useAuth();
  const helpline = useHelpline();
  const phone = session?.user.phone ?? '';
  const [note, setNote] = useState<string | null>(null);
  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);

  async function emailSupport() {
    setNote(null);
    try {
      await Linking.openURL(supportMailLink(t('closure.closedMailSubject'), t('closure.closedMailBody', { phone: phone || '-' })));
    } catch {
      if (mounted.current) setNote(t('closure.closedNoMailApp', { address: SUPPORT_EMAIL }));
    }
  }

  async function check() {
    setNote(null);
    await onCheck();
    if (mounted.current) setNote(t('closure.closedStill'));
  }

  return (
    <ScrollView contentContainerStyle={[styles.root, { paddingTop: insets.top + 24, paddingBottom: insets.bottom + 24 }]} bounces={false}>
      <Crest size={88} />
      <AppText variant="h2" color={colors.greenDark} style={styles.center}>
        {t('closure.closedTitle')}
      </AppText>
      <AppText variant="small" color={colors.signIn.fieldText} style={styles.center}>
        {t('closure.closedBody')}
      </AppText>
      <View style={styles.buttons}>
        {helpline ? <PrimaryButton label={t('closure.closedCall', { number: helpline })} onPress={() => void Linking.openURL(`tel:${helpline}`)} showArrow={false} /> : null}
        <OutlineButton label={t('closure.closedEmail')} icon={<MailIcon size={20} color={colors.signIn.hero} />} onPress={() => void emailSupport()} />
        <OutlineButton label={t('temp.status.refresh')} icon={<HomeIcon size={20} color={colors.signIn.hero} />} onPress={() => void check()} loading={checking} />
        {note ? (
          <Text accessibilityRole="alert" style={styles.note}>
            {note}
          </Text>
        ) : null}
      </View>
      <AppText variant="caption" color={colors.signIn.footnote} style={styles.center}>
        {t('temp.signedInAs', { phone: phone ? maskPhone(phone) : '' })}
      </AppText>
      <TextLink label={t('temp.signOut')} onPress={() => void supabase.auth.signOut()} />
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  root: { flexGrow: 1, alignItems: 'center', justifyContent: 'center', gap: 14, paddingHorizontal: 26 },
  center: { textAlign: 'center' },
  buttons: { alignSelf: 'stretch', gap: 12, marginTop: 8 },
  note: { fontFamily: fontFamily.semibold, fontSize: 13, color: colors.muted, textAlign: 'center' },
});
