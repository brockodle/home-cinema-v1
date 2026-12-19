import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { colors } from '../theme/tokens';
import { useLibraryNav } from './LibraryNavProvider';

type Props = {
  title: string;
  accent?: string;
  /** Hide entirely (e.g. player theater-fill). */
  hidden?: boolean;
  right?: React.ReactNode;
};

/**
 * Thin top bar matching LibraryShell — drawer affordance + section title.
 * Used on library routes and item / TV / player for continuity.
 */
export function AppChrome({ title, accent, hidden, right }: Props) {
  const insets = useSafeAreaInsets();
  const { openDrawer } = useLibraryNav();
  if (hidden) return null;
  return (
    <View style={[styles.appBar, { paddingTop: insets.top + 6 }]}>
      <Pressable
        onPress={openDrawer}
        style={styles.menuBtn}
        hitSlop={8}
        accessibilityLabel="Open navigation"
      >
        <Text style={styles.menuIcon}>☰</Text>
      </Pressable>
      <Text
        style={StyleSheet.flatten([
          styles.title,
          accent ? { color: accent } : null,
        ])}
        numberOfLines={1}
      >
        {title}
      </Text>
      {right ?? <View style={{ width: 44 }} />}
    </View>
  );
}

const styles = StyleSheet.create({
  appBar: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingHorizontal: 8,
    paddingBottom: 10,
    backgroundColor: colors.surface2,
    borderBottomWidth: StyleSheet.hairlineWidth,
    borderBottomColor: colors.border,
    minHeight: 52,
  },
  menuBtn: {
    width: 44,
    height: 44,
    alignItems: 'center',
    justifyContent: 'center',
  },
  menuIcon: { color: colors.onSurface, fontSize: 22 },
  title: {
    flexGrow: 1,
    flexShrink: 1,
    flexBasis: 0,
    textAlign: 'center',
    fontFamily: 'Oxanium_600SemiBold',
    fontSize: 16,
    color: colors.onSurface,
  },
});
