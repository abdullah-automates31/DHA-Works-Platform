import { useRouter } from 'expo-router';
import { useRef, useState } from 'react';
import { KeyboardAvoidingView, Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { AboutBox } from '@/components/AboutBox';
import { DetailSkeleton, SkeletonGroup } from '@/components/Skeleton';
import { PrimaryButton } from '@/components/AuthForm';
import { VoiceIntro, type Recorded } from '@/components/VoiceIntro';
import { ChevronLeftIcon } from '@/components/icons';
import { FieldError } from '@/components/onboarding';
import { Scroll } from '@/components/Scroll';
import { saveIntroduction, type IntroductionClient } from '@/features/work/introduction';
import { aboutChanged, checkVoice } from '@/features/work/rules';
import { useWork } from '@/features/work/useWork';
import { voiceStorage } from '@/features/work/voiceStorage';
import { t } from '@/i18n';
import { useAuth } from '@/lib/auth';
import { supabase } from '@/lib/supabase';
import { showToast } from '@/lib/toast';
import { useActionLock } from '@/lib/useActionLock';
import { colors, fontFamily } from '@/theme';

// Profile > Introduction (Shariq, 2 Nov): the worker's voice introduction and a written "about" text, editable any time.
// Same voice card and storage rules as the application's "Your work" step; business rules stay in update_worker_details.
export default function IntroductionScreen() {
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const { session } = useAuth();
  const work = useWork();
  const userId = session?.user.id ?? '';

  return (
    <View style={styles.root}>
      <View style={[styles.top, { paddingTop: insets.top + 8 }]}>
        <Pressable accessibilityRole="button" accessibilityLabel={t('common.back')} onPress={() => router.back()} style={styles.back}>
          <ChevronLeftIcon size={22} color={colors.greenDark} />
        </Pressable>
        <Text style={styles.topTitle}>{t('introduction.title')}</Text>
        <View style={{ width: 44, height: 44 }} />
      </View>
      {work.status === 'loading' ? (
        <SkeletonGroup>
          <DetailSkeleton />
        </SkeletonGroup>
      ) : null}
      {work.status === 'error' ? (
        <View style={{ padding: 20, gap: 14 }}>
          <FieldError>{t('introduction.errors.loadFailed')}</FieldError>
          <PrimaryButton label={t('common.back')} onPress={() => router.back()} showArrow={false} />
        </View>
      ) : null}
      {work.status === 'ready' ? <IntroductionForm work={work} userId={userId} /> : null}
    </View>
  );
}

type Ready = Extract<ReturnType<typeof useWork>, { status: 'ready' }>;

function IntroductionForm({ work, userId }: { work: Ready; userId: string }) {
  const [about, setAbout] = useState(work.about);
  const [savedAbout, setSavedAbout] = useState(work.about);
  const [savedVoicePath, setSavedVoicePath] = useState(work.voicePath);
  const [recorded, setRecorded] = useState<Recorded | null>(null);
  const [voiceMessage, setVoiceMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const { busy: saving, run } = useActionLock();
  // This recording, already in storage from a try that failed afterwards: the next try uses it again.
  const uploaded = useRef<{ recording: Recorded; path: string } | null>(null);
  const [justSaved, setJustSaved] = useState(false);

  const hasRecording = recorded !== null || savedVoicePath !== null;
  const playbackUri = recorded?.uri ?? work.voiceUrl;
  const dirty = recorded !== null || aboutChanged(about, savedAbout);

  async function onSave() {
    if (!dirty) return;
    setError(null);
    setJustSaved(false);
    await run(async () => {

      let newVoice: ArrayBuffer | null = null;
      if (recorded) {
        try {
          newVoice = await (await fetch(recorded.uri)).arrayBuffer();
        } catch {
          setError(t('introduction.errors.voice'));
          return;
        }
        const check = checkVoice(newVoice.byteLength, recorded.durationMs);
        if (!check.ok) {
          setError(check.reason === 'tooShort' ? t('work.errors.voiceTooShort') : t('introduction.errors.voice'));
          return;
        }
      }

      const client: IntroductionClient = {
        ...voiceStorage(userId),
        updateDetails: ({ voicePath, about: text }) =>
          supabase.rpc('update_worker_details', {
            p_voice_intro_path: voicePath ?? undefined,
            p_about: text ?? undefined,
          }),
      };
      const result = await saveIntroduction(client, {
        newVoice,
        previousVoicePath: savedVoicePath,
        uploadedVoicePath: uploaded.current && uploaded.current.recording === recorded ? uploaded.current.path : null,
        strayVoicePath: uploaded.current && uploaded.current.recording !== recorded ? uploaded.current.path : null,
        about: aboutChanged(about, savedAbout) ? about : null,
      });
      if (!result.ok) {
        if (recorded && result.uploadedPath) uploaded.current = { recording: recorded, path: result.uploadedPath };
        else if (uploaded.current?.recording === recorded) uploaded.current = null;
        setError(t(result.key));
        return;
      }
      uploaded.current = null;
      // What is on screen is now what is saved. The new recording keeps playing from the local file.
      setSavedAbout(about.trim());
      setAbout(about.trim());
      if (result.voicePath) setSavedVoicePath(result.voicePath);
      setJustSaved(true);
      showToast(t('introduction.saved'));
    });
  }
  const insets = useSafeAreaInsets();

  return (
    <KeyboardAvoidingView style={{ flex: 1 }} behavior="padding">
      <Scroll contentContainerStyle={styles.content} keyboardShouldPersistTaps="handled" keyboardDismissMode="on-drag">
        <Text style={styles.subtitle}>{t('introduction.subtitle')}</Text>
        <VoiceIntro
          playbackUri={playbackUri}
          hasRecording={hasRecording}
          onRecorded={(next) => {
            setRecorded(next);
            setJustSaved(false);
          }}
          onError={setVoiceMessage}
        />
        {voiceMessage ? <FieldError>{voiceMessage}</FieldError> : null}
        <AboutBox
          label={t('introduction.aboutLabel')}
          hint={t('introduction.aboutHint')}
          placeholder={t('introduction.aboutPlaceholder')}
          value={about}
          onChange={(text) => {
            setAbout(text);
            setJustSaved(false);
          }}
        />
        {error ? <FieldError>{error}</FieldError> : null}
        {justSaved && !dirty ? <Text style={styles.saved}>{t('introduction.saved')}</Text> : null}
      </Scroll>
      <View style={[styles.footer, { paddingBottom: 20 + insets.bottom }]}>
        <PrimaryButton label={t('introduction.save')} onPress={() => void onSave()} loading={saving} disabled={!dirty} showArrow={false} />
      </View>
    </KeyboardAvoidingView>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: colors.background },
  top: { flexDirection: 'row', alignItems: 'center', gap: 12, paddingHorizontal: 20, paddingBottom: 12 },
  back: { width: 44, height: 44, borderRadius: 22, backgroundColor: '#fff', alignItems: 'center', justifyContent: 'center' },
  topTitle: { flex: 1, textAlign: 'center', fontFamily: fontFamily.extrabold, fontSize: 18, color: colors.ink },
  content: { paddingHorizontal: 20, paddingTop: 2, paddingBottom: 24, gap: 14 },
  subtitle: { fontFamily: fontFamily.regular, fontSize: 13, lineHeight: 19.5, color: colors.muted },
  saved: { fontFamily: fontFamily.extrabold, fontSize: 13, color: colors.green, textAlign: 'center' },
  footer: { paddingHorizontal: 20, paddingTop: 8, paddingBottom: 20 },
});
