import { StyleSheet, Text, View } from 'react-native';

import { LoadMoreFooter } from '@/components/LoadMoreFooter';
import { SectionTitle, SettingsTop, settingsStyles } from '@/components/SettingsParts';
import { JobCardSkeleton, SkeletonGroup } from '@/components/Skeleton';
import { PrimaryButton } from '@/components/AuthForm';
import { Scroll } from '@/components/Scroll';
import { hireAgainPercent, monthLabel, scoreText, type ReviewRow, type ReviewSummary } from '@/features/reviews/rules';
import { useMyReviews } from '@/features/reviews/useMyReviews';
import { t } from '@/i18n';
import { colors, fontFamily } from '@/theme';

// Profile > Ratings and reviews. STARS ONLY (owner, 1 Dec 2026): the overall rating, the three category scores, the hire-again
// result, and for each review its month, broad trade and stars. No customer name, phone, address, job or comment is ever shown.
export default function ReviewsScreen() {
  const { state, reload, loadMore } = useMyReviews();

  return (
    <View style={settingsStyles.root}>
      <SettingsTop title={t('reviews.title')} />
      <Scroll contentContainerStyle={settingsStyles.content}>
        {state.status === 'loading' ? (
          <SkeletonGroup style={{ gap: 12 }}>
            <JobCardSkeleton />
            <JobCardSkeleton />
          </SkeletonGroup>
        ) : null}

        {state.status === 'error' ? (
          <View style={styles.errorBox}>
            <Text style={styles.errorTitle}>{t('reviews.loadFailedTitle')}</Text>
            <Text style={settingsStyles.body}>{t('reviews.loadFailedBody')}</Text>
            <PrimaryButton label={t('common.retry')} onPress={() => void reload()} showArrow={false} />
          </View>
        ) : null}

        {state.status === 'ready' ? (
          <>
            <Summary summary={state.summary} />
            <Text style={settingsStyles.body}>{t('reviews.privacy')}</Text>
            {state.rows.length === 0 ? (
              <View style={styles.card}>
                <Text style={styles.emptyTitle}>{t('reviews.emptyTitle')}</Text>
                <Text style={settingsStyles.body}>{t('reviews.emptyBody')}</Text>
              </View>
            ) : (
              <>
                <SectionTitle>{t('reviews.listTitle')}</SectionTitle>
                {state.rows.map((row) => (
                  <ReviewCard key={row.id} row={row} />
                ))}
                <LoadMoreFooter hasMore={state.hasMore} loading={state.loadingMore} failed={state.moreFailed} onLoad={() => void loadMore()} skeleton={<JobCardSkeleton />} />
              </>
            )}
          </>
        ) : null}
      </Scroll>
    </View>
  );
}

function Summary({ summary }: { summary: ReviewSummary }) {
  const percent = hireAgainPercent(summary);
  return (
    <View style={styles.card} accessibilityLabel={t('reviews.overall')}>
      <Text style={styles.label}>{t('reviews.overall')}</Text>
      <Text style={styles.big}>{summary.count > 0 ? `${scoreText(summary.average)} / 5` : '-'}</Text>
      {summary.count > 0 ? <Text style={settingsStyles.body}>{summary.count === 1 ? t('reviews.basedOnOne') : t('reviews.basedOn', { count: summary.count })}</Text> : null}
      {summary.count > 0 ? (
        <View style={styles.scores}>
          <Score label={t('reviews.behaviour')} value={summary.behaviour} />
          <Score label={t('reviews.completeness')} value={summary.completeness} />
          <Score label={t('reviews.quality')} value={summary.quality} />
        </View>
      ) : null}
      {percent !== null ? <Text style={styles.hire}>{t('reviews.hireAgain', { percent })}</Text> : null}
    </View>
  );
}

function Score({ label, value }: { label: string; value: number | null }) {
  return (
    <View style={styles.score}>
      <Text style={styles.scoreValue}>{scoreText(value)}</Text>
      <Text style={styles.scoreLabel}>{label}</Text>
    </View>
  );
}

function ReviewCard({ row }: { row: ReviewRow }) {
  return (
    <View style={styles.card} accessible accessibilityLabel={`${monthLabel(row.month)}, ${row.category}, ${t('reviews.stars', { value: scoreText(row.score) })}`}>
      <View style={styles.head}>
        <Text style={styles.month}>{monthLabel(row.month)}</Text>
        {row.category ? (
          <View style={styles.chip}>
            <Text style={styles.chipText}>{row.category}</Text>
          </View>
        ) : null}
        <View style={{ flex: 1 }} />
        <Text style={styles.cardScore}>{scoreText(row.score)} <Text style={{ color: colors.star }}>★</Text></Text>
      </View>
      <View style={styles.scores}>
        <Score label={t('reviews.behaviour')} value={row.behaviour} />
        <Score label={t('reviews.completeness')} value={row.completeness} />
        <Score label={t('reviews.quality')} value={row.quality} />
      </View>
      <Text style={[styles.hireRow, { color: row.hireAgain ? colors.chip.done.fg : colors.muted }]}>{t(row.hireAgain ? 'reviews.wouldHire' : 'reviews.wouldNotHire')}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  card: { backgroundColor: '#fff', borderRadius: 20, padding: 16, gap: 8 },
  label: { fontFamily: fontFamily.extrabold, fontSize: 13, color: colors.muted },
  big: { fontFamily: fontFamily.extrabold, fontSize: 34, color: colors.greenDark },
  scores: { flexDirection: 'row', gap: 8, marginTop: 4 },
  score: { flex: 1, backgroundColor: colors.mint, borderRadius: 14, paddingVertical: 10, alignItems: 'center', gap: 2 },
  scoreValue: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.greenDark },
  scoreLabel: { fontFamily: fontFamily.semibold, fontSize: 11, color: colors.muted, textAlign: 'center' },
  hire: { fontFamily: fontFamily.extrabold, fontSize: 14, color: colors.greenDark, marginTop: 4 },
  head: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  month: { fontFamily: fontFamily.extrabold, fontSize: 15, color: colors.ink },
  chip: { backgroundColor: colors.mint, borderRadius: 12, paddingVertical: 3, paddingHorizontal: 10 },
  chipText: { fontFamily: fontFamily.extrabold, fontSize: 12, color: colors.greenDark },
  cardScore: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.greenDark },
  hireRow: { fontFamily: fontFamily.extrabold, fontSize: 13 },
  emptyTitle: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.greenDark },
  errorBox: { backgroundColor: colors.mint, borderRadius: 18, padding: 16, gap: 10 },
  errorTitle: { fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.greenDark },
});
