import { Pressable, StyleSheet, Text, View } from 'react-native';

import type { ArrivalSlot } from '@/features/quote/arrival';
import { colors, fontFamily } from '@/theme';

// The arrival times on one day, as tappable chips (8 AM, 8:30 AM ... 9 PM). Used on the quote form (the worker proposes a
// time) and when answering the customer request for another time.
export function ArrivalPicker({ slots, value, onChange, emptyText }: { slots: ArrivalSlot[]; value: string | null; onChange: (iso: string) => void; emptyText: string }) {
  if (slots.length === 0) return <Text style={styles.empty}>{emptyText}</Text>;
  return (
    <View style={styles.grid} accessibilityRole="radiogroup">
      {slots.map((slot) => {
        const on = value === slot.iso;
        return (
          <Pressable
            key={slot.iso}
            accessibilityRole="radio"
            accessibilityState={{ selected: on }}
            accessibilityLabel={slot.label}
            onPress={() => onChange(slot.iso)}
            style={[styles.chip, on && styles.chipOn]}
          >
            <Text style={[styles.chipText, on && { color: '#fff' }]} numberOfLines={1}>
              {slot.label}
            </Text>
          </Pressable>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  chip: { minWidth: 82, paddingHorizontal: 12, height: 40, borderRadius: 20, backgroundColor: '#fff', borderWidth: 1.5, borderColor: 'rgba(10,61,40,0.18)', alignItems: 'center', justifyContent: 'center' },
  chipOn: { backgroundColor: colors.green, borderColor: colors.green },
  chipText: { fontFamily: fontFamily.bold, fontSize: 13, color: colors.ink },
  empty: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.muted },
});
