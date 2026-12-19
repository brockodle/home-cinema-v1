import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { colors } from '../theme/tokens';

export type BreadcrumbCrumb = {
  label: string;
  onPress?: () => void;
};

type Props = {
  crumbs: BreadcrumbCrumb[];
  accent?: string;
};

/** Flutter-style path trail: TV › Show › Episode */
export function BreadcrumbTrail({ crumbs, accent }: Props) {
  if (!crumbs.length) return null;
  return (
    <View style={styles.row}>
      {crumbs.map((c, i) => {
        const last = i === crumbs.length - 1;
        return (
          <View key={`${c.label}-${i}`} style={styles.item}>
            {i > 0 ? <Text style={styles.sep}>›</Text> : null}
            {c.onPress && !last ? (
              <Pressable onPress={c.onPress} hitSlop={8}>
                <Text
                  style={[
                    styles.link,
                    accent ? { color: accent } : null,
                  ]}
                  numberOfLines={1}
                >
                  {c.label}
                </Text>
              </Pressable>
            ) : (
              <Text
                style={[styles.current, last && styles.currentStrong]}
                numberOfLines={1}
              >
                {c.label}
              </Text>
            )}
          </View>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  row: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    alignItems: 'center',
    paddingHorizontal: 16,
    paddingVertical: 8,
    gap: 2,
  },
  item: { flexDirection: 'row', alignItems: 'center', maxWidth: '100%' },
  sep: {
    color: colors.onSurfaceVariant,
    marginHorizontal: 6,
    fontSize: 14,
  },
  link: {
    color: colors.neutralPrimary,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 13,
  },
  current: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_400Regular',
    fontSize: 13,
  },
  currentStrong: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
  },
});
