import { useRouter } from 'expo-router';
import { useRef, useState } from 'react';
import { KeyboardAvoidingView, StyleSheet, Text, View } from 'react-native';

import { AboutBox } from '@/components/AboutBox';
import { TextLink } from '@/components/AuthForm';
import { BottomBar, FieldError, NumberField, OnboardingTop, Pill, Stepper } from '@/components/onboarding';
import { VoiceIntro, type Recorded } from '@/components/VoiceIntro';
import { Scroll } from '@/components/Scroll';
import {
  aboutChanged,
  canSubmitWork,
  checkVoice,
  digitsOnly,
  parseYears,
  toggleTrade,
} from '@/features/work/rules';
import { submitApplication, type SubmitClient } from '@/features/work/submit';
import { useWork } from '@/features/work/useWork';
import { voiceStorage } from '@/features/work/voiceStorage';
import { t } from '@/i18n';
import { useAuth } from '@/lib/auth';
import { useMyProfile } from '@/lib/profile';
import { supabase } from '@/lib/supabase';
import { useActionLock } from '@/lib/useActionLock';
import { colors, fontFamily } from '@/theme';

// W03b Your work: trades, areas, experience, optional voice introduction, then "Submit application". (No visit fee any more: owner, 6 Dec 2026.)
// The voice file goes to the worker's own folder in worker-media; the business rules stay in the database RPCs.
export default function WorkScreen() {
  const router = useRouter();
  const { session } = useAuth();
  const { refresh } = useMyProfile();
  const work = useWork();
  const userId = session?.user.id ?? '';

  if (work.status === 'loading') {
    return <View style={styles.root} />;
  }
  if (work.status === 'error') {
    return (
      <View style={[styles.root, { padding: 26, justifyContent: 'center', gap: 16 }]}>
        <FieldError>{t('work.errors.network')}</FieldError>
        <TextLink label={t('common.back')} onPress={() => router.replace('/documents')} />
      </View>
    );
  }

  return <WorkForm work={work} userId={userId} refresh={refresh} onBack={() => router.replace('/documents')} />;
}

type Ready = Extract<ReturnType<typeof useWork>, { status: 'ready' }>;

function WorkForm({ work, userId, refresh, onBack }: { work: Ready; userId: string; refresh: () => Promise<void>; onBack: () => void }) {
  const [selected, setSelected] = useState<number[]>(work.selected);
  const [areaSel, setAreaSel] = useState<number[]>(work.areas);
  const [years, setYears] = useState(work.years === null ? '' : String(work.years));
  const [about, setAbout] = useState(work.about);
  const [recorded, setRecorded] = useState<Recorded | null>(null);
  const [voiceMessage, setVoiceMessage] = useState<string | null>(null);
  const [errors, setErrors] = useState<{ trades?: string; areas?: string; years?: string }>({});
  const [formError, setFormError] = useState<string | null>(null);
  const { busy: submitting, run } = useActionLock();
  // This recording, already in storage from a try that failed afterwards: the next try uses it again.
  const uploaded = useRef<{ recording: Recorded; path: string } | null>(null);

  // Submit stays unclickable until a trade and an area are chosen (the documents were checked on the step before).
  const ready = canSubmitWork(selected, areaSel);
  const hasRecording = recorded !== null || work.voicePath !== null;
  const playbackUri = recorded?.uri ?? work.voiceUrl;

  async function onSubmit() {
    if (!ready) return;
    const yearsResult = parseYears(years);
    const next = {
      trades: selected.length > 0 ? undefined : t('work.errors.pickTrade'),
      areas: areaSel.length > 0 ? undefined : t('work.errors.areas'),
      years: yearsResult.ok ? undefined : t('work.errors.years'),
    };
    setErrors(next);
    setFormError(null);
    if (next.trades || next.areas || next.years || !yearsResult.ok) return;

    await run(async () => {
      let newVoice: ArrayBuffer | null = null;
      if (recorded) {
        try {
          newVoice = await (await fetch(recorded.uri)).arrayBuffer();
        } catch {
          setFormError(t('work.errors.voice'));
          return;
        }
        const check = checkVoice(newVoice.byteLength, recorded.durationMs);
        if (!check.ok) {
          setFormError(check.reason === 'tooShort' ? t('work.errors.voiceTooShort') : t('work.errors.voice'));
          return;
        }
      }

      const client: SubmitClient = {
        ...voiceStorage(userId),
        setCategories: (ids) => supabase.rpc('set_my_categories', { p_category_ids: ids }),
        setAreas: (phases) => supabase.rpc('set_my_areas', { p_phases: phases }),
        updateDetails: ({ years: y, fee: f, voicePath, about: text }) =>
          supabase.rpc('update_worker_details', {
            p_experience_years: y ?? undefined,
            p_visit_fee: f ?? undefined,
            p_voice_intro_path: voicePath ?? undefined,
            p_about: text ?? undefined,
          }),
        submit: () => supabase.rpc('submit_for_review'),
      };
      const result = await submitApplication(client, {
        tradeIds: selected,
        areas: areaSel,
        years: yearsResult.value,
        fee: null, // the visit fee is not asked any more; a fee saved earlier is left as it is
        newVoice,
        previousVoicePath: work.voicePath,
        uploadedVoicePath: uploaded.current && uploaded.current.recording === recorded ? uploaded.current.path : null,
        strayVoicePath: uploaded.current && uploaded.current.recording !== recorded ? uploaded.current.path : null,
        about: aboutChanged(about, work.about) ? about : null,
      });
      if (!result.ok) {
        if (recorded && result.uploadedPath) uploaded.current = { recording: recorded, path: result.uploadedPath };
        else if (uploaded.current?.recording === recorded) uploaded.current = null;
        setFormError(t(result.key));
        return;
      }
      uploaded.current = null;
      // The profile is now "pending": the route guard moves the worker to the under-review screen.
      await refresh();
    });
  }

  return (
    <View style={styles.root}>
      <OnboardingTop step={3} onBack={onBack} />
      <KeyboardAvoidingView style={{ flex: 1 }} behavior="padding">
        <Scroll contentContainerStyle={styles.content} keyboardShouldPersistTaps="handled" keyboardDismissMode="on-drag">
          <Stepper current={3} />
          <View style={styles.heading}>
            <Text style={styles.title}>{t('work.title')}</Text>
            <Text style={styles.subtitle}>{t('work.subtitle')}</Text>
          </View>

          <View style={{ gap: 6 }}>
            <Text style={styles.label}>{t('work.expertise')}</Text>
            <Text style={styles.hint}>{t('work.expertiseHint')}</Text>
            <View style={styles.pills}>
              {work.trades.map((trade) => (
                <Pill
                  key={trade.id}
                  label={trade.name}
                  on={selected.includes(trade.id)}
                  onPress={() => {
                    setSelected((s) => toggleTrade(s, trade.id));
                    if (errors.trades) setErrors((e) => ({ ...e, trades: undefined }));
                  }}
                />
              ))}
            </View>
            {errors.trades ? <FieldError>{errors.trades}</FieldError> : null}
          </View>

          <View style={{ gap: 6 }}>
            <Text style={styles.label}>{t('work.areas')}</Text>
            <Text style={styles.hint}>{t('work.areasHint')}</Text>
            <View style={styles.pills}>
              {work.phases.map((phase) => (
                <Pill
                  key={phase}
                  label={t('areas.phase', { n: phase })}
                  on={areaSel.includes(phase)}
                  onPress={() => {
                    setAreaSel((s) => toggleTrade(s, phase));
                    if (errors.areas) setErrors((e) => ({ ...e, areas: undefined }));
                  }}
                />
              ))}
            </View>
            {errors.areas ? <FieldError>{errors.areas}</FieldError> : null}
          </View>

          <View style={styles.pair}>
            <NumberField
              label={t('work.experience')}
              suffix={t('work.years')}
              value={years}
              onChangeText={(v) => {
                setYears(digitsOnly(v, 2));
                if (errors.years) setErrors((e) => ({ ...e, years: undefined }));
              }}
              maxLength={2}
              error={Boolean(errors.years)}
            />
          </View>
          {errors.years ? <FieldError>{errors.years}</FieldError> : null}

          <VoiceIntro
            playbackUri={playbackUri}
            hasRecording={hasRecording}
            onRecorded={setRecorded}
            onError={setVoiceMessage}
          />
          {voiceMessage ? <FieldError>{voiceMessage}</FieldError> : null}
          <AboutBox
            label={t('work.about')}
            hint={t('work.aboutHint')}
            placeholder={t('work.aboutPlaceholder')}
            value={about}
            onChange={setAbout}
          />
          {formError ? <FieldError>{formError}</FieldError> : null}
        </Scroll>
        <BottomBar label={t('work.submit')} onPress={() => void onSubmit()} loading={submitting} disabled={!ready} hideArrow />
      </KeyboardAvoidingView>
    </View>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: colors.background },
  content: { paddingHorizontal: 20, paddingTop: 6, paddingBottom: 24, gap: 14 },
  heading: { gap: 4 },
  title: { fontFamily: fontFamily.extrabold, fontSize: 26, lineHeight: 30, letterSpacing: -0.26, color: colors.ink },
  subtitle: { fontFamily: fontFamily.regular, fontSize: 13, lineHeight: 19.5, color: colors.muted },
  label: { fontFamily: fontFamily.bold, fontSize: 12, color: colors.muted },
  hint: { fontFamily: fontFamily.medium, fontSize: 12, color: colors.muted, marginTop: -4 },
  pills: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  pair: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
});
