import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

// Layout rules found on the Moto (font scale 1.3, 6 Dec 2026). They read the source so the three problems cannot come back.
// Phone checks at font scales 1.0, 1.3 and 1.5 are the real proof; these keep the constructions that make them hold.

const SRC = join(import.meta.dirname, '..');
const read = (path: string) => readFileSync(join(SRC, path), 'utf8');
const MY_JOBS = read('app/(app)/(tabs)/my-jobs.tsx');
const PARTS = read('components/MyJobParts.tsx');
const STATUS = read('app/(app)/job/[id]/status.tsx');

test('My jobs: four tabs flow onto a second row instead of breaking a word or shrinking the text', () => {
  assert.ok(/seg:\s*\{[^}]*flexWrap:\s*'wrap'/.test(MY_JOBS), 'the tab row wraps');
  assert.ok(/segButton:\s*\{[^}]*flexGrow:\s*1/.test(MY_JOBS), 'each tab grows to share the row');
  assert.ok(!/segButton:\s*\{[^}]*flex:\s*1\b/.test(MY_JOBS), 'tabs are not forced to equal narrow widths');
  assert.ok(!/adjustsFontSizeToFit|minimumFontScale/.test(MY_JOBS), 'the label is never shrunk: the phone font scale is kept');
  assert.ok(!/allowFontScaling=\{false\}|maxFontSizeMultiplier/.test(MY_JOBS), 'font scaling is not switched off or capped');
});

test('job card: "Overdue by N days" is part of the visit paragraph and can never reach the card edge', () => {
  assert.ok(/<Text style=\{styles\.visitText\}>\s*\{visit\}\s*\{overdue \? <Text style=\{styles\.overdueText\}>/.test(PARTS), 'the overdue text is nested inside the visit text');
  assert.ok(/visitText:\s*\{\s*flex:\s*1/.test(PARTS), 'the visit text takes the row width and wraps inside it');
  assert.ok(!/columnGap|rowGap/.test(PARTS), 'no side-by-side texts that can overflow the padding');
  assert.ok(PARTS.includes("replace(/ /g, '\\u00A0')"), 'the overdue phrase never splits across two lines');
});

test('overdue visit: Call customer and Contact DHA support are on the card and in the red box, and wrap instead of being clipped (11 Dec)', () => {
  assert.ok(/overdueActions:\s*\{[^}]*flexWrap:\s*'wrap'/.test(PARTS), 'the card buttons wrap onto a second row');
  assert.ok(/overdueBtn:\s*\{[^}]*minHeight/.test(PARTS) && !/overdueBtn:\s*\{[^}]*\bheight:/.test(PARTS), 'minHeight, not height: large text is never clipped');
  assert.ok(/\{overdue \? \(\s*<View style=\{styles\.overdueActions\}>/.test(PARTS), 'only an overdue card has the buttons');
  assert.ok(PARTS.includes("t('myjobs.callCustomer')") && PARTS.includes("t('myjobs.contactSupport')"), 'the card has both buttons');
  assert.ok(MY_JOBS.includes('onSupport={openSupport}') && MY_JOBS.includes("router.push('/help')"), 'the list opens Help and support');
  assert.ok(STATUS.includes("router.push('/help')") && STATUS.includes("t('myjobs.callCustomer')"), 'the red box on the job screen has Call customer and Contact DHA support');
  assert.ok(/overdueRow:\s*\{[^}]*flexWrap:\s*'wrap'/.test(STATUS), 'the buttons in the red box wrap');
  assert.ok(STATUS.includes("t('myjobs.overdueCouldNot')"), 'I could not come stays (the normal cancellation request; nothing is cancelled silently)');
});

test('job screen: an expired job does not show two cards with the same title', () => {
  assert.ok(/hidesStatusNote\(kind, closure\)/.test(STATUS), 'the generic note steps aside when the closure card has the details');
});

test('iPhone tab bar is the system one (Liquid Glass on iOS 26); Android keeps the designed bar', () => {
  const IOS = read('app/(app)/(tabs)/_layout.ios.tsx');
  const BASE = read('app/(app)/(tabs)/_layout.tsx');
  assert.ok(/from 'expo-router\/native-tabs'/.test(IOS), 'iOS uses the native tab bar');
  for (const name of ['home', 'open-jobs', 'my-jobs', 'profile']) assert.ok(IOS.includes(`name="${name}"`), `iOS has the ${name} tab`);
  assert.ok(/<Tabs\b/.test(BASE) && /TabBar/.test(BASE) && !/native-tabs/.test(BASE), 'the shared layout still draws the designed bar for Android');
});

test('the Visit DHA HQ screen is the attention variant (green header, Action needed tag, bold reason card)', () => {
  const STATUS_SCREEN = read('app/(app)/status.tsx');
  const TEMP = read('components/TempScreen.tsx');
  assert.ok(/variant=\{kind === 'visit_hq' \? 'attention' : 'plain'\}/.test(STATUS_SCREEN), 'only the visit HQ state is highlighted');
  assert.ok(/variant === 'attention'/.test(TEMP) && TEMP.includes('temp.status.actionNeeded'), 'the attention layout carries the Action needed tag');
});

test('iPhone: every tab list lets iOS keep its end clear of the floating tab bar (Show more was hidden behind it)', () => {
  for (const name of ['home', 'open-jobs', 'my-jobs', 'profile']) {
    const src = read(`app/(app)/(tabs)/${name}.tsx`);
    assert.ok(/<ScrollView[^>]*contentInsetAdjustmentBehavior="automatic"/s.test(src), `${name}: the list has automatic content insets`);
  }
});
