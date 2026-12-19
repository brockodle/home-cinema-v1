import React, { useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';
import { useRouter } from 'expo-router';
import {
  setImmichApiKey,
  setImmichBaseUrl,
  getImmichApiKey,
  getImmichBaseUrl,
} from '../../src/immich/immichClient';
import { safeGoBack } from '../../src/navigation/safeGoBack';
import { colors, spacing } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';

export default function PhotosSettingsScreen() {
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const [base, setBase] = useState('');
  const [key, setKey] = useState('');
  const [saved, setSaved] = useState(false);

  React.useEffect(() => {
    void (async () => {
      setBase((await getImmichBaseUrl()) ?? '');
      setKey((await getImmichApiKey()) ?? '');
    })();
  }, []);

  const onSave = async () => {
    await setImmichBaseUrl(base);
    await setImmichApiKey(key);
    setSaved(true);
    setTimeout(() => safeGoBack(router, '/photos/gallery'), 400);
  };

  return (
    <View style={styles.page}>
      <Text style={styles.label}>Immich base URL</Text>
      <TextInput
        style={styles.input}
        value={base}
        onChangeText={setBase}
        autoCapitalize="none"
        placeholder="http://nas.example:2283"
        placeholderTextColor={colors.onSurfaceVariant}
      />
      <Text style={styles.label}>API key</Text>
      <TextInput
        style={styles.input}
        value={key}
        onChangeText={setKey}
        autoCapitalize="none"
        secureTextEntry
        placeholder="x-api-key"
        placeholderTextColor={colors.onSurfaceVariant}
      />
      <Pressable style={[styles.btn, { backgroundColor: accent }]} onPress={() => void onSave()}>
        <Text style={styles.btnText}>{saved ? 'Saved' : 'Save'}</Text>
      </Pressable>
    </View>
  );
}

const styles = StyleSheet.create({
  page: { flex: 1, padding: spacing.pageH, backgroundColor: colors.surface, gap: 8 },
  label: { color: colors.onSurfaceVariant, marginTop: 12, fontFamily: 'Exo2_600SemiBold' },
  input: {
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: 12,
    padding: 12,
    color: colors.onSurface,
    backgroundColor: colors.surface2,
  },
  btn: {
    marginTop: 24,
    padding: 14,
    borderRadius: 12,
    alignItems: 'center',
  },
  btnText: { color: colors.surface, fontFamily: 'Exo2_600SemiBold' },
});
