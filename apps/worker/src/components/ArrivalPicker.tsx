import { useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { customSlot, quickSlots, type ArrivalSlot, type CustomProblem, type SlotRange } from '@/features/quote/arrival';
import { t, type TranslationKey } from '@/i18n';
import { colors, fontFamily } from '@/theme';

// The arrival times on one day: five quick times (9 AM, 11 AM, 2 PM, 4 PM, 6 PM) plus "Other time", where the worker types any minute
// (for example 3:10 PM). Used on the quote form (the worker proposes a time) and when answering the customer's request for
// another time (then `range` keeps a typed time inside the window the customer gave).
export function ArrivalPicker({
  slots,
  value,
  onChange,
  emptyText,
  date,
  range,
}: {
  slots: ArrivalSlot[];
  value: string | null;
  onChange: (iso: string | null) => void;
  emptyText: string;
  /** The day (2026-11-30). Without it there is no "Other time". */
  date?: string | null;
  range?: SlotRange;
}) {
  const [custom, setCustom] = useState(false);
  const [hour, setHour] = useState('');
  const [minute, setMinute] = useState('');
  const [pm, setPm] = useState(true);

  const canType = Boolean(date);
  const typed = custom ? customSlot(date ?? null, { hour, minute, pm }, new Date(), range) : null;
  const problem: CustomProblem | null = typed && !typed.ok && typed.problem !== 'incomplete' ? typed.problem : null;

  function update(next: { hour?: string; minute?: string; pm?: boolean }) {
    const h = next.hour ?? hour;
    const m = next.minute ?? minute;
    const p = next.pm ?? pm;
    if (next.hour !== undefined) setHour(h);
    if (next.minute !== undefined) setMinute(m);
    if (next.pm !== undefined) setPm(p);
    const result = customSlot(date ?? null, { hour: h, minute: m, pm: p }, new Date(), range);
    onChange(result.ok ? result.slot.iso : null);
  }

  if (slots.length === 0 && !canType) return <Text style={styles.empty}>{emptyText}</Text>;
  return (
    <View style={{ gap: 10 }}>
      {slots.length === 0 ? <Text style={styles.empty}>{emptyText}</Text> : null}
      <View style={styles.grid} accessibilityRole="radiogroup">
        {quickSlots(slots).map((slot) => {
          const on = !custom && value === slot.iso;
          return (
            <Pressable
              key={slot.iso}
              accessibilityRole="radio"
              accessibilityState={{ selected: on }}
              accessibilityLabel={slot.label}
              onPress={() => {
                setCustom(false);
                onChange(slot.iso);
              }}
              style={[styles.chip, on && styles.chipOn]}
            >
              <Text style={[styles.chipText, on && { color: colors.onSelected }]} numberOfLines={1}>
                {slot.label}
              </Text>
            </Pressable>
          );
        })}
        {canType ? (
          <Pressable
            accessibilityRole="radio"
            accessibilityState={{ selected: custom }}
            accessibilityLabel={t('quote.arrivalOther')}
            onPress={() => {
              const next = !custom;
              setCustom(next);
              if (next) update({});
              else onChange(null);
            }}
            style={[styles.chip, styles.otherChip, custom && styles.chipOn]}
          >
            <Text style={[styles.chipText, custom && { color: colors.onSelected }]} numberOfLines={1}>
              {t('quote.arrivalOther')}
            </Text>
          </Pressable>
        ) : null}
      </View>

      {custom ? (
        <View style={styles.customBox}>
          <Text style={styles.customLabel}>{t('quote.arrivalOtherHint')}</Text>
          <View style={styles.customRow}>
            <TextInput
              accessibilityLabel={t('quote.arrivalHour')}
              style={[styles.input, problem === 'invalid' && styles.inputBad]}
              value={hour}
              onChangeText={(v) => update({ hour: v.replace(/\D/g, '').slice(0, 2) })}
              placeholder={t('quote.arrivalHour')}
              placeholderTextColor={colors.muted}
              keyboardType="number-pad"
              maxLength={2}
            />
            <Text style={styles.colon}>:</Text>
            <TextInput
              accessibilityLabel={t('quote.arrivalMinute')}
              style={[styles.input, problem === 'invalid' && styles.inputBad]}
              value={minute}
              onChangeText={(v) => update({ minute: v.replace(/\D/g, '').slice(0, 2) })}
              placeholder={t('quote.arrivalMinute')}
              placeholderTextColor={colors.muted}
              keyboardType="number-pad"
              maxLength={2}
            />
            <View style={styles.ampm}>
              {[false, true].map((isPm) => (
                <Pressable key={String(isPm)} accessibilityRole="radio" accessibilityState={{ selected: pm === isPm }} onPress={() => update({ pm: isPm })} style={[styles.ampmBtn, pm === isPm && styles.chipOn]}>
                  <Text style={[styles.chipText, pm === isPm && { color: colors.onSelected }]}>{isPm ? 'PM' : 'AM'}</Text>
                </Pressable>
              ))}
            </View>
          </View>
          {typed && typed.ok ? <Text style={styles.okText}>{t('quote.arrivalOtherOk', { time: typed.slot.label })}</Text> : null}
          {problem ? <Text style={styles.badText}>{t(PROBLEM_KEY[problem])}</Text> : null}
        </View>
      ) : null}
    </View>
  );
}

const PROBLEM_KEY: Record<CustomProblem, TranslationKey> = {
  incomplete: 'quote.arrivalOtherInvalid',
  invalid: 'quote.arrivalOtherInvalid',
  hours: 'quote.arrivalOtherHours',
  soon: 'quote.arrivalOtherSoon',
  range: 'quote.arrivalOtherRange',
};

const styles = StyleSheet.create({
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 8 },
  chip: { minWidth: 82, paddingHorizontal: 12, height: 40, borderRadius: 20, backgroundColor: '#fff', borderWidth: 1.5, borderColor: 'rgba(8,43,87,0.18)', alignItems: 'center', justifyContent: 'center' },
  otherChip: { borderStyle: 'dashed' },
  chipOn: { backgroundColor: colors.selected, borderColor: colors.selected },
  chipText: { fontFamily: fontFamily.bold, fontSize: 13, color: colors.ink },
  empty: { fontFamily: fontFamily.semibold, fontSize: 13, lineHeight: 19, color: colors.muted },
  customBox: { backgroundColor: '#fff', borderRadius: 16, padding: 12, gap: 8, borderWidth: 1.5, borderColor: 'rgba(8,43,87,0.18)' },
  customLabel: { fontFamily: fontFamily.bold, fontSize: 12, color: colors.muted },
  customRow: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  input: { width: 64, height: 44, borderRadius: 14, borderWidth: 1.5, borderColor: colors.signIn.fieldBorder, textAlign: 'center', fontFamily: fontFamily.extrabold, fontSize: 16, color: colors.ink, backgroundColor: '#F4F6F9' },
  inputBad: { borderColor: '#B3261E' },
  colon: { fontFamily: fontFamily.extrabold, fontSize: 18, color: colors.ink },
  ampm: { flexDirection: 'row', gap: 6, marginLeft: 4 },
  ampmBtn: { minWidth: 52, height: 44, borderRadius: 22, backgroundColor: '#fff', borderWidth: 1.5, borderColor: 'rgba(8,43,87,0.18)', alignItems: 'center', justifyContent: 'center' },
  okText: { fontFamily: fontFamily.bold, fontSize: 13, color: colors.greenDark },
  badText: { fontFamily: fontFamily.semibold, fontSize: 12.5, lineHeight: 18, color: '#B3261E' },
});
