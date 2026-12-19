import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useRouter } from 'expo-router';
import { colors } from '../../../src/theme/tokens';
import { useLibraryTheme } from '../../../src/theme/ThemeProvider';

/** Photos hub — opens Immich-backed gallery routes. */
export default function PhotosSectionScreen() {
  const router = useRouter();
  const { accent } = useLibraryTheme();

  return (
    <View style={styles.root}>
      <Text style={styles.lead}>
        Photos sync through Immich. Open the gallery or server settings below.
      </Text>
      <Pressable
        style={[styles.btn, { backgroundColor: accent }]}
        onPress={() => router.push('/photos/gallery')}
      >
        <Text style={styles.btnDark}>Open gallery</Text>
      </Pressable>
      <Pressable
        style={[styles.btn, styles.outline]}
        onPress={() => router.push('/photos/settings')}
      >
        <Text style={styles.btnLight}>Immich settings</Text>
      </Pressable>
    </View>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, padding: 24, gap: 14, backgroundColor: '#0A0C12' },
  lead: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_400Regular',
    lineHeight: 22,
    marginBottom: 8,
  },
  btn: {
    minHeight: 48,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 16,
  },
  outline: { borderWidth: 1, borderColor: colors.border },
  btnDark: {
    color: '#0A0C12',
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 15,
  },
  btnLight: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 15,
  },
});
