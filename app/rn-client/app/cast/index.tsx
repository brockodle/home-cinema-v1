import React, { useEffect, useState } from 'react';
import {
  ActivityIndicator,
  FlatList,
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { useLocalSearchParams } from 'expo-router';
import { castPlayMedia, listCastDevices, type CastDevice } from '../../src/cast/castApi';
import { colors, spacing } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';

export default function CastScreen() {
  const { path, root, title } = useLocalSearchParams<{
    path?: string;
    root?: string;
    title?: string;
  }>();
  const { accent } = useLibraryTheme();
  const [devices, setDevices] = useState<CastDevice[]>([]);
  const [loading, setLoading] = useState(true);
  const [status, setStatus] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const d = await listCastDevices();
        if (!cancelled) setDevices(d);
      } catch (e) {
        if (!cancelled) setStatus(e instanceof Error ? e.message : String(e));
      } finally {
        if (!cancelled) setLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  const play = async (deviceId: string) => {
    if (!path) {
      setStatus('Open Cast from an item to play.');
      return;
    }
    setStatus('Starting…');
    try {
      await castPlayMedia({
        deviceId,
        path: decodeURIComponent(String(path)),
        root: Number(root ?? 0) || 0,
        title: title ? String(title) : undefined,
      });
      setStatus('Cast session requested.');
    } catch (e) {
      setStatus(e instanceof Error ? e.message : String(e));
    }
  };

  if (loading) {
    return (
      <View style={styles.center}>
        <ActivityIndicator color={accent} />
      </View>
    );
  }

  return (
    <View style={styles.page}>
      <Text style={styles.heading}>Cast devices</Text>
      {status ? <Text style={styles.status}>{status}</Text> : null}
      <FlatList
        data={devices}
        keyExtractor={(d) => d.id}
        ListEmptyComponent={
          <Text style={styles.empty}>No devices found.</Text>
        }
        renderItem={({ item }) => (
          <Pressable
            style={[styles.row, { borderColor: accent }]}
            onPress={() => void play(item.id)}
          >
            <Text style={styles.name}>{item.name}</Text>
            {item.host ? (
              <Text style={styles.host}>{item.host}</Text>
            ) : null}
          </Pressable>
        )}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  page: { flex: 1, padding: spacing.pageH, backgroundColor: colors.surface },
  center: { flex: 1, alignItems: 'center', justifyContent: 'center' },
  heading: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_600SemiBold',
    fontSize: 20,
    marginBottom: 12,
  },
  status: { color: colors.onSurfaceVariant, marginBottom: 12 },
  empty: { color: colors.onSurfaceVariant, marginTop: 24 },
  row: {
    padding: 14,
    borderRadius: 12,
    borderWidth: 1,
    marginBottom: 10,
    backgroundColor: colors.surface2,
  },
  name: { color: colors.onSurface, fontFamily: 'Exo2_600SemiBold' },
  host: { color: colors.onSurfaceVariant, fontSize: 12, marginTop: 4 },
});
