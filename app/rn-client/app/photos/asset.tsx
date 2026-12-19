import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { Stack, useLocalSearchParams, useRouter } from 'expo-router';
import { Image } from 'expo-image';
import { createImmichClientFromStore } from '../../src/immich/immichClient';
import { safeGoBack } from '../../src/navigation/safeGoBack';
import { colors } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';

export default function PhotoAssetScreen() {
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const { id } = useLocalSearchParams<{ id: string }>();
  const [uri, setUri] = React.useState<string | null>(null);
  const [apiKey, setApiKey] = React.useState<string | null>(null);
  const [error, setError] = React.useState<string | null>(null);

  React.useEffect(() => {
    void (async () => {
      const c = await createImmichClientFromStore();
      if (!c || !id) {
        setError(!id ? 'Missing photo id' : 'Immich not configured');
        return;
      }
      setApiKey(c.apiKey);
      setUri(c.thumbnailUrl(String(id), 'preview'));
      setError(null);
    })();
  }, [id]);

  return (
    <View style={styles.fill}>
      <Stack.Screen
        options={{
          title: 'Photo',
          headerLeft: () => (
            <Pressable
              onPress={() => safeGoBack(router, '/photos/gallery')}
              hitSlop={12}
              style={{ paddingHorizontal: 4, paddingVertical: 8 }}
            >
              <Text style={{ color: accent, fontSize: 16 }}>‹ Back</Text>
            </Pressable>
          ),
        }}
      />
      {error ? (
        <View style={styles.center}>
          <Text style={styles.error}>{error}</Text>
        </View>
      ) : !uri ? (
        <View style={styles.center}>
          <Text style={{ color: colors.onSurfaceVariant }}>Loading…</Text>
        </View>
      ) : (
        <Image
          source={{ uri, headers: apiKey ? { 'x-api-key': apiKey } : undefined }}
          style={styles.img}
          contentFit="contain"
        />
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  fill: { flex: 1, backgroundColor: '#000' },
  img: { flex: 1 },
  center: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    backgroundColor: colors.surface,
  },
  error: { color: '#E86B8A', padding: 24, textAlign: 'center' },
});
