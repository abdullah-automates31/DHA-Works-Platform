import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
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

test('job card: "Overdue by N days" sits bottom right, on the date line (owner, 16 Dec), and can never reach the card edge', () => {
  assert.ok(/<View style=\{styles\.visitRow\}>\s*<Text style=\{styles\.visitDate\}>\{visit\}<\/Text>\s*\{overdue \? <Text style=\{styles\.overdueText\}>/.test(PARTS), 'date first, then the overdue text, in one row');
  assert.ok(/visitRow:\s*\{[^}]*flexWrap:\s*'wrap'/.test(PARTS), 'the row wraps instead of pushing text off the card');
  assert.ok(/overdueText:\s*\{[^}]*marginLeft:\s*'auto'/.test(PARTS), 'the overdue text is pushed to the right corner, also on its own line');
  assert.ok(/visitDate:\s*\{[^}]*flexShrink:\s*1/.test(PARTS), 'the date shrinks and wraps inside the card');
  assert.ok(!/priceCol/.test(PARTS), 'nothing is under the price any more');
  assert.ok(!/columnGap|rowGap/.test(PARTS), 'no side-by-side texts that can overflow the padding');
  assert.ok(PARTS.includes("replace(/ /g, '\\u00A0')"), 'the overdue phrase never splits across two lines');
});

test('job cards have no buttons: Call customer, Contact DHA support and I could not come are on the job screen only, and wrap there (12 Dec)', () => {
  assert.ok(!/callPhone|overdueActions|overdueBtn|onSupport/.test(PARTS), 'the My jobs card has no action buttons');
  assert.ok(!MY_JOBS.includes('onSupport') && !MY_JOBS.includes('openSupport'), 'the list passes no action to the card');
  assert.ok(STATUS.includes("router.push('/help')") && STATUS.includes("t('myjobs.callCustomer')"), 'the red box on the job screen has Call customer and Contact DHA support');
  assert.ok(/overdueRow:\s*\{[^}]*flexWrap:\s*'wrap'/.test(STATUS), 'the buttons in the red box wrap');
  assert.ok(STATUS.includes("t('myjobs.overdueCouldNot')"), 'I could not come stays (the normal cancellation request; nothing is cancelled silently)');
});

test('job screen: an expired job does not show two cards with the same title', () => {
  assert.ok(/hidesStatusNote\(kind, closure\)/.test(STATUS), 'the generic note steps aside when the closure card has the details');
});

test('iPhone uses the same designed tab bar as Android: no Liquid Glass system tabs (owner, 16 Dec)', () => {
  const BASE = read('app/(app)/(tabs)/_layout.tsx');
  assert.ok(!existsSync(join(SRC, 'app/(app)/(tabs)/_layout.ios.tsx')), 'no iPhone-only tab layout');
  assert.ok(/<Tabs\b/.test(BASE) && /TabBar/.test(BASE) && !/native-tabs/.test(BASE), 'one designed bar for both phones');
});

test('the Visit DHA HQ screen is the attention variant (green header, Action needed tag, bold reason card)', () => {
  const STATUS_SCREEN = read('app/(app)/status.tsx');
  const TEMP = read('components/TempScreen.tsx');
  assert.ok(/variant=\{kind === 'visit_hq' \? 'attention' : 'plain'\}/.test(STATUS_SCREEN), 'only the visit HQ state is highlighted');
  assert.ok(/variant === 'attention'/.test(TEMP) && TEMP.includes('temp.status.actionNeeded'), 'the attention layout carries the Action needed tag');
});

test('sign-in hero: the three chips show their full label and wrap instead of cutting it (16 Dec, Moto font 1.3)', () => {
  const HERO = read('components/AuthHero.tsx');
  assert.ok(!/numberOfLines/.test(HERO), 'no label is cut to one line with "..."');
  assert.ok(/chips:\s*\{[^}]*flexWrap:\s*'wrap'/.test(HERO), 'the chip row wraps');
  assert.ok(!/chips:\s*\{[^}]*position:\s*'absolute'/.test(HERO), 'the chips are not pinned over the text');
  assert.ok(/minHeight:\s*328/.test(HERO) && !/[^n]height:\s*328/i.test(HERO.replace(/minHeight/g, '')), 'the hero grows with its content');
});

test('sign-in hero: the "DHA Works" wordmark is one colour (sky blue "Works" blended into the gradient, 16 Dec)', () => {
  const HERO = read('components/AuthHero.tsx');
  assert.ok(!/<Text style=\{styles\.gold\}>Works<\/Text>/.test(HERO), '"Works" is not sky blue on the blue gradient');
});

test('Open jobs: Newest/Nearest and the distance pill sit side by side on a 360 dp phone at font 1.15 (Moto, 16 Dec)', () => {
  const FEED = read('app/(app)/(tabs)/open-jobs.tsx');
  const pad = (name: string) => Number(new RegExp(`${name}: \\{[^}]*paddingHorizontal: (\\d+)`).exec(FEED)?.[1]);
  assert.ok(pad('segItem') <= 13, 'sort switch items: at most 13 padding');
  assert.ok(pad('radius') <= 11, 'distance pill: at most 11 padding');
  assert.match(FEED, /controls: \{[^}]*flexWrap: 'wrap'[^}]*columnGap: 8/, 'still wraps with larger text, never runs off the screen');
});

test('no page ends under Android navigation buttons: every non-tab page list is <Scroll> (owner, 16 Dec, Moto)', async () => {
  const { readdirSync, statSync } = await import('node:fs');
  const walk = (dir: string): string[] =>
    readdirSync(join(SRC, dir)).flatMap((n) => {
      const p = `${dir}/${n}`;
      return statSync(join(SRC, p)).isDirectory() ? walk(p) : /\.tsx$/.test(n) ? [p] : [];
    });
  // These pad the bottom inset themselves (full screens, a photo viewer) or are tabs, which sit above the tab bar.
  const OWN = new Set(['components/ClosedScreen.tsx', 'components/SuspendedScreen.tsx', 'components/CrashBoundary.tsx', 'components/AuthScreen.tsx', 'components/JobDetailParts.tsx', 'components/Scroll.tsx', 'app/(app)/job/[id]/customer.tsx']);
  const offenders = [...walk('app'), ...walk('components')]
    .filter((p) => !p.includes('(tabs)') && !OWN.has(p))
    .filter((p) => /<ScrollView\b(?![^>]*\bhorizontal\b)/.test(read(p)));
  assert.deepEqual(offenders, [], 'use <Scroll> from components/Scroll.tsx so the last row clears the navigation buttons');
  const SCROLL = read('components/Scroll.tsx');
  assert.match(SCROLL, /paddingBottom: base \+ insets\.bottom/);
  assert.match(read('components/onboarding.tsx'), /Math\.max\(22, insets\.bottom \+ 10\)/, 'BottomBar button clears the navigation buttons');
  assert.match(read('components/SettingsParts.tsx'), /Math\.max\(14, insets\.bottom \+ 10\)/, 'SaveBar clears the navigation buttons');
});
