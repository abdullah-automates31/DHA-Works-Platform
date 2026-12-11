import { useRouter } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, RefreshControl, ScrollView, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { PrimaryButton } from '@/components/AuthForm';
import { LoadMoreFooter } from '@/components/LoadMoreFooter';
import { JobCardSkeleton, SkeletonGroup } from '@/components/Skeleton';
import { MyJobCard } from '@/components/MyJobParts';
import { statusHref } from '@/features/job/routes';
import { inTabJob, tabLabel, type MyJobsTab } from '@/features/myjobs/rules';
import { useMyJobs, useOverdueCount } from '@/features/myjobs/useMyJobs';
import { t } from '@/i18n';
import { useNow } from '@/lib/useNow';
import { colors, fontFamily } from '@/theme';

const TABS: { key: MyJobsTab; label: 'myjobs.tabActive' | 'myjobs.tabCompleted' | 'myjobs.tabOverdue' | 'myjobs.tabAll' }[] = [
  { key: 'active', label: 'myjobs.tabActive' },
  { key: 'overdue', label: 'myjobs.tabOverdue' },
  { key: 'completed', label: 'myjobs.tabCompleted' },
  { key: 'all', label: 'myjobs.tabAll' },
];

// W11 My jobs: every job the worker engaged with, from worker_jobs (live). Active / Completed / All.
// The resident's name, phone and plot appear only on jobs the worker won (the database sends nothing earlier).
export default function MyJobsScreen() {
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const [tab, setTab] = useState<MyJobsTab>('active');
  // Each tab loads and pages its own list, 20 cards at a time ("Show more" only when that tab has more).
  const { data, refresh, refreshing, loadMore, loadingMore, moreFailed } = useMyJobs(tab);
  // Refreshed every minute, so the Overdue chip, the Overdue tab and "Overdue by 5 hours" stay right on a screen left open.
  const now = useNow();
  const openJob = useCallback((id: string) => router.push(statusHref(id)), [router]);

  const jobs = data.status === 'ready' ? data.jobs.filter((j) => inTabJob(j, tab, now)) : [];
  // The number behind "Overdue" (only above 0). On the Overdue tab itself the list on screen is the truth.
  const loadedOverdue = useOverdueCount();
  const overdueCount = tab === 'overdue' && data.status === 'ready' ? jobs.length : loadedOverdue;
  const openSupport = useCallback(() => router.push('/help'), [router]);

  return (
    <View style={styles.root}>
      <View style={[styles.top, { paddingTop: insets.top + 8 }]}>
        <Text style={styles.title}>{t('myjobs.title')}</Text>
      </View>

      {/* No automatic loading near the end: 20 cards, then the worker taps "Show more" (owner, 28 Nov). */}
      <ScrollView
        // iPhone: the system tab bar floats over the list (Liquid Glass), so let iOS keep the end of the list clear of it.
        contentInsetAdjustmentBehavior="automatic"
        contentContainerStyle={styles.content}
        refreshControl={<RefreshControl refreshing={refreshing} onRefresh={() => void refresh()} tintColor={colors.green} />}
      >
        <View style={styles.seg} accessibilityRole="tablist">
          {TABS.map(({ key, label }) => (
            <Pressable
              key={key}
              accessibilityRole="tab"
              accessibilityState={{ selected: tab === key }}
              onPress={() => setTab(key)}
              style={[styles.segButton, tab === key && styles.segOn]}
            >
              <Text style={[styles.segText, tab === key && { color: '#fff' }]} numberOfLines={1}>
                {key === 'overdue' ? tabLabel(t(label), overdueCount) : t(label)}
              </Text>
            </Pressable>
          ))}
        </View>

        {data.status === 'loading' ? (
          <SkeletonGroup style={{ gap: 12 }}>
            <JobCardSkeleton />
            <JobCardSkeleton />
            <JobCardSkeleton />
          </SkeletonGroup>
        ) : null}

        {data.status === 'error' ? (
          <View style={styles.message}>
            <Text style={styles.messageTitle}>{t('myjobs.errorTitle')}</Text>
            <Text style={styles.messageBody}>{t('myjobs.errorBody')}</Text>
            <PrimaryButton label={t('common.retry')} onPress={() => void refresh()} showArrow={false} />
          </View>
        ) : null}

        {data.status === 'ready' && jobs.length === 0 ? (
          <View style={styles.message}>
            <Text style={styles.messageTitle}>{t(tab === 'completed' ? 'myjobs.emptyCompletedTitle' : tab === 'overdue' ? 'myjobs.emptyOverdueTitle' : 'myjobs.emptyTitle')}</Text>
            <Text style={styles.messageBody}>{t(tab === 'completed' ? 'myjobs.emptyCompletedBody' : tab === 'overdue' ? 'myjobs.emptyOverdueBody' : 'myjobs.emptyBody')}</Text>
          </View>
        ) : null}

        {/* Every job the worker engaged with opens its status screen (W12); a rejected quote is a plain record. */}
        {jobs.map((job, index) => (
          <MyJobCard key={job.id} job={job} index={index} now={now} onOpen={openJob} onSupport={openSupport} />
        ))}

        {data.status === 'ready' ? (
          <LoadMoreFooter hasMore={data.hasMore} loading={loadingMore} failed={moreFailed} onLoad={() => void loadMore()} skeleton={<JobCardSkeleton />} />
        ) : null}
      </ScrollView>
    </View>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: colors.background },
  top: { paddingHorizontal: 20, paddingBottom: 10 },
  title: { fontFamily: fontFamily.extrabold, fontSize: 28, lineHeight: 34, letterSpacing: -0.28, color: colors.ink },
  content: { paddingHorizontal: 20, paddingTop: 8, paddingBottom: 24, gap: 12 },
  seg: { flexDirection: 'row', flexWrap: 'wrap', backgroundColor: '#fff', borderRadius: 14, padding: 4, gap: 4 },
  // Each tab is as wide as its word (plus padding) and grows to share the row. Text keeps the phone's font size: on a large-text or narrow phone the
  // tabs that do not fit flow onto a second row instead of a word breaking ("Complet / ed") or the text shrinking.
  segButton: { flexGrow: 1, flexBasis: 'auto', minHeight: 40, borderRadius: 10, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 12 },
  segOn: { backgroundColor: colors.green },
  segText: { fontFamily: fontFamily.bold, fontSize: 13, color: colors.muted, textAlign: 'center' },
  message: { backgroundColor: colors.mint, borderRadius: 18, padding: 16, gap: 8, marginTop: 4 },
  messageTitle: { fontFamily: fontFamily.extrabold, fontSize: 15, color: colors.greenDark },
  messageBody: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.muted },
});
