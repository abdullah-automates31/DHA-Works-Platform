import { useCallback, useState } from 'react';
import { RefreshControl, StyleSheet, Text, View } from 'react-native';

import { PrimaryButton } from '@/components/AuthForm';
import { LoadMoreFooter } from '@/components/LoadMoreFooter';
import { NoticeListSkeleton, SkeletonGroup } from '@/components/Skeleton';
import { Scroll } from '@/components/Scroll';
import { aboutKindLabel, describeAbout, jobReference, openedLine, type AboutReport } from '@/features/myreports/about';
import { useReportsAboutMe } from '@/features/myreports/useReportsAboutMe';
import { t } from '@/i18n';
import { nearEnd } from '@/lib/paging';
import { colors, fontFamily } from '@/theme';

// Complaints filed about this worker, once DHA has opened or closed them (migration 0099, audit items 4 and 5). Read-only: a worker cannot
// edit or delete a complaint. It shows the category, the job, where the case stands and what staff wrote for the worker; never who
// complained or what they wrote.
export function AboutMeReports() {
  const { data, reload, loadMore, loadingMore, moreFailed } = useReportsAboutMe();
  const [pulling, setPulling] = useState(false);
  const pull = useCallback(async () => {
    setPulling(true);
    try {
      await reload();
    } finally {
      setPulling(false);
    }
  }, [reload]);

  if (data.status === 'loading') {
    return (
      <SkeletonGroup style={{ paddingHorizontal: 20 }}>
        <NoticeListSkeleton />
      </SkeletonGroup>
    );
  }
  if (data.status === 'error') {
    return (
      <View style={styles.message}>
        <Text style={styles.messageTitle}>{t('aboutReports.errorTitle')}</Text>
        <Text style={styles.messageBody}>{t('aboutReports.errorBody')}</Text>
        <PrimaryButton label={t('common.retry')} onPress={() => void reload()} showArrow={false} />
      </View>
    );
  }
  if (data.status !== 'ready') return null;

  return (
    <Scroll
      contentContainerStyle={styles.content}
      scrollEventThrottle={200}
      onScroll={(event) => {
        if (nearEnd(event.nativeEvent)) void loadMore();
      }}
      refreshControl={<RefreshControl refreshing={pulling} onRefresh={() => void pull()} tintColor={colors.green} />}>
      <Text style={styles.note}>{t('aboutReports.note')}</Text>
      {data.reports.length === 0 ? (
        <View style={styles.empty}>
          <Text style={styles.emptyTitle}>{t('aboutReports.emptyTitle')}</Text>
          <Text style={styles.emptyBody}>{t('aboutReports.emptyBody')}</Text>
        </View>
      ) : null}
      {data.reports.map((report) => (
        <AboutCard key={report.id} report={report} />
      ))}
      <LoadMoreFooter hasMore={data.hasMore} loading={loadingMore} failed={moreFailed} onLoad={() => void loadMore()} skeleton={<NoticeListSkeleton rows={2} />} />
    </Scroll>
  );
}

function AboutCard({ report }: { report: AboutReport }) {
  const view = describeAbout(report);
  const chip = colors.chip[view.tone];
  const job = jobReference(report);
  return (
    <View accessible accessibilityLabel={`${aboutKindLabel(report.kind)}. ${view.label}. ${view.hint}. ${view.action}`} style={styles.card}>
      <View style={styles.cardHead}>
        <View style={{ flex: 1, gap: 2 }}>
          <Text style={styles.kind}>{aboutKindLabel(report.kind)}</Text>
          {job ? <Text style={styles.sub}>{job}</Text> : null}
          <Text style={styles.code}>{report.code}</Text>
        </View>
        <View style={[styles.chip, { backgroundColor: chip.bg }]}>
          <Text style={[styles.chipText, { color: chip.fg }]}>{view.label}</Text>
        </View>
      </View>
      <Text style={styles.hint}>{view.hint}</Text>
      {report.staffMessage ? <Text style={styles.staff}>{t('aboutReports.staffMessage', { message: report.staffMessage })}</Text> : null}
      <Text style={styles.action}>{view.action}</Text>
      {report.systemGenerated ? <Text style={styles.dates}>{t('aboutReports.automatic')}</Text> : null}
      <Text style={styles.dates}>{openedLine(report)}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  content: { paddingHorizontal: 20, paddingTop: 2, paddingBottom: 32, gap: 12 },
  note: { fontFamily: fontFamily.semibold, fontSize: 12.5, lineHeight: 18, color: colors.muted },
  card: { backgroundColor: '#fff', borderRadius: 20, padding: 16, gap: 10 },
  cardHead: { flexDirection: 'row', alignItems: 'flex-start', gap: 10 },
  kind: { fontFamily: fontFamily.extrabold, fontSize: 15, color: colors.ink },
  sub: { fontFamily: fontFamily.semibold, fontSize: 12.5, color: colors.muted },
  code: { fontFamily: fontFamily.semibold, fontSize: 11.5, color: colors.muted },
  chip: { borderRadius: 13, paddingHorizontal: 10, paddingVertical: 5 },
  chipText: { fontFamily: fontFamily.extrabold, fontSize: 11.5 },
  hint: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.ink },
  staff: { fontFamily: fontFamily.bold, fontSize: 13, lineHeight: 19, color: colors.greenDark },
  action: { fontFamily: fontFamily.semibold, fontSize: 12.5, lineHeight: 18, color: colors.muted },
  dates: { fontFamily: fontFamily.semibold, fontSize: 11.5, color: colors.muted },
  empty: { alignItems: 'center', gap: 8, paddingVertical: 48 },
  emptyTitle: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.ink },
  emptyBody: { fontFamily: fontFamily.semibold, fontSize: 13, color: colors.muted, textAlign: 'center' },
  message: { margin: 20, backgroundColor: colors.mint, borderRadius: 18, padding: 16, gap: 10 },
  messageTitle: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.greenDark },
  messageBody: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.muted },
});
