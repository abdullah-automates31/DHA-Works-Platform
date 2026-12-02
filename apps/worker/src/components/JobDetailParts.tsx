import { Image } from 'expo-image';
import { useAudioPlayer, useAudioPlayerStatus, setAudioModeAsync } from 'expo-audio';
import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Modal, Pressable, ScrollView, StyleSheet, Text, useWindowDimensions, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import type { JobContact } from '@/features/job/useJob';
import { customerHref } from '@/features/job/routes';
import { formatDuration } from '@/features/work/rules';
import { t } from '@/i18n';
import { stableCacheKey, stableSource } from '@/lib/image';
import { colors, fontFamily } from '@/theme';

import { ChevronRightIcon, PauseIcon, PlayIcon, UserIcon, UsersIcon } from './icons';

// Pieces of W08 Job detail (worker/screens/w-job.dc.html). Only what a worker may see before acceptance:
// photos, the description, the voice note, how many others are interested, and a "Verified resident" card with
// the phase. The resident's name, phone, plot and address are never shown here (docs/DECISIONS.md, UI-UX section 8).

const TILE_TINTS = ['#CFE0D6', '#F6E7B4', '#D6E6F7'];

export function PhotoRow({ photos }: { photos: string[] }) {
  const [open, setOpen] = useState<number | null>(null);
  const { width } = useWindowDimensions();
  const insets = useSafeAreaInsets();
  if (photos.length === 0) return null;
  // Up to three tiles fit the width like the design; more photos make the row scroll sideways.
  const scroll = photos.length > 3;
  // Each tile opens the photo full size (swipe for the others, tap anywhere to close).
  const tiles = photos.map((uri, index) => (
    <Pressable
      key={stableCacheKey(uri)}
      accessibilityRole="imagebutton"
      accessibilityLabel={t('job.photoOpen', { n: index + 1 })}
      onPress={() => setOpen(index)}
      style={scroll ? styles.photoFixed : styles.photoFlex}
    >
      <Image
        source={stableSource(uri)}
        contentFit="cover"
        cachePolicy="memory-disk"
        transition={150}
        style={[styles.photo, { backgroundColor: TILE_TINTS[index % 3] }]}
      />
    </Pressable>
  ));
  return (
    <>
      {scroll ? (
        <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={styles.photoScroll}>
          {tiles}
        </ScrollView>
      ) : (
        <View style={styles.photoRow}>{tiles}</View>
      )}
      <Modal visible={open !== null} transparent animationType="fade" onRequestClose={() => setOpen(null)}>
        <View style={[styles.bigBackdrop, { paddingTop: insets.top + 12, paddingBottom: insets.bottom + 12 }]}>
          <ScrollView
            horizontal
            pagingEnabled
            showsHorizontalScrollIndicator={false}
            contentOffset={{ x: (open ?? 0) * width, y: 0 }}
            style={{ flex: 1 }}
          >
            {photos.map((uri, index) => (
              <Pressable key={stableCacheKey(uri)} onPress={() => setOpen(null)} accessibilityRole="button" accessibilityLabel={t('job.photoClose')} style={{ width, paddingHorizontal: 12 }}>
                <Image source={stableSource(uri)} contentFit="contain" cachePolicy="memory-disk" accessibilityLabel={t('job.photoN', { n: index + 1 })} style={{ flex: 1 }} />
              </Pressable>
            ))}
          </ScrollView>
          <Pressable onPress={() => setOpen(null)} accessibilityRole="button" accessibilityLabel={t('job.photoClose')}>
            <Text style={styles.bigClose}>{photos.length > 1 ? t('job.photoCloseSwipe') : t('job.photoClose')}</Text>
          </Pressable>
        </View>
      </Modal>
    </>
  );
}

export function InfoCard({ title, children }: { title: string; children: string }) {
  return (
    <View style={styles.card}>
      <Text style={styles.cardTitle}>{title}</Text>
      <Text style={styles.cardBody}>{children}</Text>
    </View>
  );
}

const BARS = [12, 22, 30, 16, 26, 32, 18, 12, 22, 10];

export function VoiceMessage({ uri }: { uri: string | null }) {
  const player = useAudioPlayer(uri ? { uri } : null);
  const status = useAudioPlayerStatus(player);
  const ready = uri !== null;
  const progress = status.duration > 0 ? Math.min(1, status.currentTime / status.duration) : 0;
  const on = Math.round(progress * BARS.length);

  function toggle() {
    if (!ready) return;
    if (status.playing) {
      player.pause();
      return;
    }
    if (status.didJustFinish || (status.duration > 0 && status.currentTime >= status.duration - 0.05)) void player.seekTo(0);
    void setAudioModeAsync({ allowsRecording: false, playsInSilentMode: true }).then(() => player.play());
  }

  return (
    <View style={[styles.card, styles.rowCard]}>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={status.playing ? t('job.voicePause') : t('job.voicePlay')}
        accessibilityState={{ disabled: !ready }}
        onPress={toggle}
        style={[styles.play, !ready && { opacity: 0.45 }]}
      >
        {status.playing ? <PauseIcon size={22} color="#fff" /> : <PlayIcon size={22} color="#fff" />}
      </Pressable>
      <View style={{ flex: 1, gap: 2 }}>
        <Text style={styles.cardTitle}>{t('job.voiceTitle')}</Text>
        {ready ? (
          <View style={styles.waveRow}>
            <View style={styles.wave}>
              {BARS.map((height, index) => (
                <View key={index} style={[styles.bar, { height }, index < on && { backgroundColor: colors.green }]} />
              ))}
            </View>
            <Text style={styles.duration}>{status.duration > 0 ? formatDuration(status.duration * 1000) : ''}</Text>
          </View>
        ) : (
          <Text style={styles.muted}>{t('job.voiceUnavailable')}</Text>
        )}
      </View>
    </View>
  );
}

export function InterestCard({ title, body }: { title: string; body: string }) {
  return (
    <View style={[styles.card, styles.rowCard, { backgroundColor: '#FBEFC6' }]}>
      <View style={[styles.ico, { backgroundColor: '#fff' }]}>
        <UsersIcon size={22} color="#5C4300" />
      </View>
      <View style={{ flex: 1 }}>
        <Text style={[styles.cardTitle, { color: '#3F2F00' }]}>{title}</Text>
        <Text style={[styles.sub, { color: '#5C4300' }]}>{body}</Text>
      </View>
    </View>
  );
}

/** 'Verified resident · Phase 6' bar. Tapping it opens the Customer details page (job/[id]/customer). */
export function ResidentCard({ jobId, phase, contact }: { jobId: string; phase: number; contact: JobContact | null }) {
  const router = useRouter();
  return (
    <Pressable accessibilityRole='button' accessibilityLabel={t('job.customerDetails')} onPress={() => router.push(customerHref(jobId))} style={[styles.card, styles.rowCard]}>
      <View style={styles.avatar}>
        <UserIcon size={22} color='#5C4300' />
      </View>
      <View style={{ flex: 1 }}>
        <Text style={styles.cardTitle}>{contact?.name || t('job.customer')}</Text>
        <Text style={styles.sub}>{contact ? t('job.residentPhase', { phase }) : t('job.customerTap')}</Text>
      </View>
      <View style={styles.verified}>
        <Text style={styles.verifiedText}>{t('job.verified')}</Text>
      </View>
      <ChevronRightIcon size={18} color={colors.muted} />
    </Pressable>
  );
}

const styles = StyleSheet.create({
  bigBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.92)', gap: 12 },
  bigClose: { fontFamily: fontFamily.extrabold, fontSize: 15, color: '#fff', textAlign: 'center', paddingVertical: 8 },
  photoRow: { flexDirection: 'row', gap: 8 },
  photoScroll: { gap: 8 },
  photo: { height: 112, borderRadius: 12 },
  photoFlex: { flex: 1 },
  photoFixed: { width: 112 },
  card: { backgroundColor: '#fff', borderRadius: 18, paddingVertical: 14, paddingHorizontal: 16, gap: 8 },
  rowCard: { flexDirection: 'row', alignItems: 'center', gap: 12, paddingVertical: 12, paddingHorizontal: 14 },
  cardTitle: { fontFamily: fontFamily.extrabold, fontSize: 13, color: colors.ink },
  cardBody: { fontFamily: fontFamily.regular, fontSize: 13, lineHeight: 20, color: colors.ink },
  play: { width: 44, height: 44, borderRadius: 22, backgroundColor: colors.green, alignItems: 'center', justifyContent: 'center' },
  waveRow: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  wave: { flex: 1, height: 36, flexDirection: 'row', alignItems: 'center', gap: 3 },
  bar: { width: 4, borderRadius: 2, backgroundColor: '#8DB09E' },
  duration: { fontFamily: fontFamily.bold, fontSize: 12, color: colors.muted, minWidth: 30, textAlign: 'right' },
  muted: { fontFamily: fontFamily.semibold, fontSize: 12, color: colors.muted },
  sub: { fontFamily: fontFamily.bold, fontSize: 12, lineHeight: 16, color: colors.muted },
  ico: { width: 40, height: 40, borderRadius: 12, alignItems: 'center', justifyContent: 'center' },
  avatar: { width: 44, height: 44, borderRadius: 22, backgroundColor: '#F6E7B4', alignItems: 'center', justifyContent: 'center' },
  verified: { height: 22, paddingHorizontal: 8, borderRadius: 11, backgroundColor: colors.mint, justifyContent: 'center' },
  verifiedText: { fontFamily: fontFamily.extrabold, fontSize: 11, color: colors.green },
  backdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.45)', justifyContent: 'flex-end' },
  sheet: { backgroundColor: '#fff', borderTopLeftRadius: 24, borderTopRightRadius: 24, padding: 20, paddingBottom: 28, gap: 4 },
  sheetTitle: { fontFamily: fontFamily.extrabold, fontSize: 18, color: colors.ink },
  line: { flexDirection: 'row', justifyContent: 'space-between', gap: 12 },
  lineLabel: { fontFamily: fontFamily.bold, fontSize: 13, color: colors.muted },
  lineValue: { flex: 1, textAlign: 'right', fontFamily: fontFamily.extrabold, fontSize: 14, color: colors.ink },
  callBtn: { height: 48, borderRadius: 24, backgroundColor: colors.green, flexDirection: 'row', gap: 8, alignItems: 'center', justifyContent: 'center', marginTop: 6 },
  callBtnText: { fontFamily: fontFamily.extrabold, fontSize: 15, color: '#fff' },
  closeBtn: { height: 44, alignItems: 'center', justifyContent: 'center', marginTop: 8 },
  closeText: { fontFamily: fontFamily.bold, fontSize: 14, color: colors.muted },
});
