import { NativeTabs } from 'expo-router/native-tabs';

import { t } from '@/i18n';
import { colors } from '@/theme';

// iPhone only: the system tab bar (UITabBarController). On iOS 26 and later the system draws it as Liquid Glass
// (it floats, blurs what is behind it and shrinks when the list scrolls); on older iPhones it is the normal
// translucent bar. Android and the web keep the designed bar in `_layout.tsx` + `components/TabBar.tsx`.
// The four tabs are the same as there (the design's "Requests" tab is not part of the MVP).
const INACTIVE = '#5B6B7A';

export default function TabsLayout() {
  return (
    <NativeTabs tintColor={colors.green} iconColor={{ default: INACTIVE, selected: colors.green }} minimizeBehavior="onScrollDown">
      <NativeTabs.Trigger name="home">
        <NativeTabs.Trigger.Icon sf={{ default: 'house', selected: 'house.fill' }} />
        <NativeTabs.Trigger.Label>{t('tabs.home')}</NativeTabs.Trigger.Label>
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="open-jobs">
        <NativeTabs.Trigger.Icon sf="magnifyingglass" />
        <NativeTabs.Trigger.Label>{t('tabs.openJobs')}</NativeTabs.Trigger.Label>
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="my-jobs">
        <NativeTabs.Trigger.Icon sf={{ default: 'briefcase', selected: 'briefcase.fill' }} />
        <NativeTabs.Trigger.Label>{t('tabs.myJobs')}</NativeTabs.Trigger.Label>
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="profile">
        <NativeTabs.Trigger.Icon sf={{ default: 'person', selected: 'person.fill' }} />
        <NativeTabs.Trigger.Label>{t('tabs.profile')}</NativeTabs.Trigger.Label>
      </NativeTabs.Trigger>
    </NativeTabs>
  );
}
