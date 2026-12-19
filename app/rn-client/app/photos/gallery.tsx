import React, { useEffect, useState } from 'react';
import {
  ActivityIndicator,
  FlatList,
  Pressable,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { Stack, useRouter } from 'expo-router';
import { createImmichClientFromStore } from '../../src/immich/immichClient';
import { LibraryUiScheduler } from '../../src/catalog/libraryUiScheduler';
import { safeGoBack } from '../../src/navigation/safeGoBack';
import { colors } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';

type AlbumRow = {
  id: string;
  title: string;
  assetCount?: number;
  thumbUrl?: string | null;
  apiKey?: string;
};

type AssetRow = {
  id: string;
  title: string;
  thumbUrl: string;
  apiKey: string;
};

export default function PhotosGalleryScreen() {
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const [albums, setAlbums] = useState<AlbumRow[]>([]);
  const [albumId, setAlbumId] = useState<string | null>(null);
  const [albumTitle, setAlbumTitle] = useState<string | null>(null);
  const [assets, setAssets] = useState<AssetRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadingAssets, setLoadingAssets] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    const cancel = LibraryUiScheduler.afterPaintThenIdle(() => {
      void (async () => {
        try {
          const c = await createImmichClientFromStore();
          if (!c) {
            setError('Immich not configured');
            return;
          }
          const raw = await c.albums();
          setAlbums(
            (raw as Record<string, unknown>[])
              .map((a) => {
                const id = String(a.id ?? '');
                const cover =
                  typeof a.albumThumbnailAssetId === 'string'
                    ? a.albumThumbnailAssetId
                    : null;
                return {
                  id,
                  title: String(a.albumName ?? a.name ?? 'Album'),
                  assetCount:
                    typeof a.assetCount === 'number' ? a.assetCount : undefined,
                  thumbUrl: cover ? c.thumbnailUrl(cover) : null,
                  apiKey: c.apiKey,
                };
              })
              .filter((a) => a.id)
          );
        } catch (e) {
          setError(e instanceof Error ? e.message : String(e));
        } finally {
          setLoading(false);
        }
      })();
    });
    return () => cancel();
  }, []);

  const openAlbum = (row: AlbumRow) => {
    setAlbumId(row.id);
    setAlbumTitle(row.title);
    setLoadingAssets(true);
    setAssets([]);
    void (async () => {
      try {
        const c = await createImmichClientFromStore();
        if (!c) return;
        const detail = await c.album(row.id);
        const list = Array.isArray(detail.assets)
          ? (detail.assets as Record<string, unknown>[])
          : [];
        setAssets(
          list
            .map((a) => {
              const id = String(a.id ?? '');
              if (!id) return null;
              return {
                id,
                title: String(
                  a.originalFileName ?? a.fileName ?? a.id ?? 'Photo'
                ),
                thumbUrl: c.thumbnailUrl(id),
                apiKey: c.apiKey,
              };
            })
            .filter((x): x is AssetRow => x != null)
        );
      } catch (e) {
        setError(e instanceof Error ? e.message : String(e));
        setAlbumId(null);
      } finally {
        setLoadingAssets(false);
      }
    })();
  };

  if (loading) {
    return (
      <View style={styles.center}>
        <ActivityIndicator color={accent} />
      </View>
    );
  }

  if (error && albums.length === 0) {
    return (
      <View style={styles.center}>
        <Text style={styles.error}>{error}</Text>
        <Pressable
          style={styles.link}
          onPress={() => router.push('/photos/settings')}
        >
          <Text style={{ color: accent }}>Open Immich settings</Text>
        </Pressable>
      </View>
    );
  }

  if (albumId) {
    return (
      <View style={styles.fill}>
        <Stack.Screen
          options={{
            title: albumTitle ?? 'Album',
            headerLeft: () => (
              <Pressable
                onPress={() => {
                  setAlbumId(null);
                  setAlbumTitle(null);
                  setAssets([]);
                }}
                hitSlop={12}
                style={{ paddingHorizontal: 4, paddingVertical: 8 }}
              >
                <Text style={{ color: accent, fontSize: 16 }}>‹ Albums</Text>
              </Pressable>
            ),
          }}
        />
        {loadingAssets ? (
          <View style={styles.center}>
            <ActivityIndicator color={accent} />
          </View>
        ) : (
          <FlatList
            key={`assets-grid-${albumId}`}
            contentContainerStyle={{ padding: 12, paddingBottom: 80 }}
            data={assets}
            keyExtractor={(a) => a.id}
            numColumns={3}
            ListEmptyComponent={
              <Text style={styles.empty}>No photos in this album.</Text>
            }
            renderItem={({ item }) => (
              <Pressable
                style={styles.cell}
                onPress={() =>
                  router.push({
                    pathname: '/photos/asset',
                    params: { id: item.id },
                  })
                }
              >
                <Image
                  source={{
                    uri: item.thumbUrl,
                    headers: { 'x-api-key': item.apiKey },
                  }}
                  style={styles.cellImg}
                  contentFit="cover"
                />
              </Pressable>
            )}
          />
        )}
      </View>
    );
  }

  return (
    <View style={styles.fill}>
      <Stack.Screen
        options={{
          title: 'Photo gallery',
          headerLeft: () => (
            <Pressable
              onPress={() => safeGoBack(router)}
              hitSlop={12}
              style={{ paddingHorizontal: 4, paddingVertical: 8 }}
            >
              <Text style={{ color: accent, fontSize: 16 }}>‹ Back</Text>
            </Pressable>
          ),
        }}
      />
      <FlatList
        key="albums-list"
        contentContainerStyle={{ padding: 16, paddingBottom: 80 }}
        data={albums}
        keyExtractor={(a) => a.id}
        ListEmptyComponent={<Text style={styles.empty}>No albums yet.</Text>}
        renderItem={({ item }) => (
          <Pressable style={styles.row} onPress={() => openAlbum(item)}>
            {item.thumbUrl ? (
              <Image
                source={{
                  uri: item.thumbUrl,
                  headers: item.apiKey
                    ? { 'x-api-key': item.apiKey }
                    : undefined,
                }}
                style={styles.thumb}
                contentFit="cover"
              />
            ) : (
              <View style={[styles.thumb, styles.thumbEmpty]} />
            )}
            <View style={{ flex: 1 }}>
              <Text style={styles.title}>{item.title}</Text>
              <Text style={styles.meta}>{item.assetCount ?? 0} items</Text>
            </View>
          </Pressable>
        )}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  fill: { flex: 1, backgroundColor: '#0A0C12' },
  center: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    backgroundColor: '#0A0C12',
    padding: 24,
  },
  error: { color: '#E86B8A', textAlign: 'center', marginBottom: 12 },
  link: { padding: 12 },
  empty: { color: colors.onSurfaceVariant, padding: 24 },
  row: {
    flexDirection: 'row',
    gap: 12,
    paddingVertical: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
    borderBottomColor: colors.border,
    alignItems: 'center',
  },
  thumb: {
    width: 56,
    height: 56,
    borderRadius: 4,
    backgroundColor: colors.surface3,
  },
  thumbEmpty: {},
  title: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 15,
  },
  meta: { color: colors.onSurfaceVariant, fontSize: 12, marginTop: 2 },
  cell: { flex: 1 / 3, aspectRatio: 1, padding: 2 },
  cellImg: { flex: 1, borderRadius: 2, backgroundColor: colors.surface3 },
});
