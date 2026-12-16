import type { Ref } from 'react';
import { ScrollView, StyleSheet, type ScrollViewInstance, type ScrollViewProps } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

// The page list for every screen that is not a tab (owner, 16 Dec). Since Expo SDK 53 the app draws behind Android's
// navigation buttons (edge to edge), so a plain ScrollView ended with its last row under them ("Close my account" was
// cut off on the Moto). This keeps the screen's own bottom padding and adds the system bar's height on top of it.
// Tab screens do not need it: the designed tab bar already sits above the system bar. Guard: lib/layoutRules.test.ts.

type Props = ScrollViewProps & { ref?: Ref<ScrollViewInstance> };

export function Scroll({ contentContainerStyle, ref, ...rest }: Props) {
  const insets = useSafeAreaInsets();
  const own = StyleSheet.flatten(contentContainerStyle) ?? {};
  const base = typeof own.paddingBottom === 'number' ? own.paddingBottom : typeof own.padding === 'number' ? own.padding : 0;
  return <ScrollView ref={ref} {...rest} contentContainerStyle={[contentContainerStyle, { paddingBottom: base + insets.bottom }]} />;
}
