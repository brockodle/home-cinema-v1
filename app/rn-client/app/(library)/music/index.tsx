import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  FlatList,
  Pressable,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { useRouter } from 'expo-router';
import { getHomeCinemaClient } from '../../../src/api/homeCinemaClient';
import { BrowseGridMetrics } from '../../../src/catalog/browseGridMetrics';
import {
  loadCatalogItemsByCategory,
  type CatalogItem,
} from '../../../src/catalog/lazyCatalogByCategory';
import {
  musicLetterMatchesName,
} from '../../../src/catalog/musicAlphabetFilter';
import {
  musicAlbumNameFromItem,
  musicArtistKeyFromItem,
} from '../../../src/catalog/musicLibraryPath';
import {
  musicCompositeAlbumKey,
  musicCompositeAlbumDisplayTitle,
  musicCompositeAlbumArtist,
} from '../../../src/catalog/musicAlphabetFilter';
import { LibraryUiScheduler } from '../../../src/catalog/libraryUiScheduler';
import { LibraryUserPriorityGate } from '../../../src/catalog/libraryUserPriorityGate';
import { CatalogRefreshBus } from '../../../src/catalog/catalogRefreshBus';
import { rowPosterLocalKey, rowPosterUrl } from '../../../src/catalog/browseCommon';
import { colors } from '../../../src/theme/tokens';
import { useLibraryTheme } from '../../../src/theme/ThemeProvider';
import { MaskedContentHost } from '../../../src/ui/loading/MaskedContentHost';
import { HomeCinemaLoader } from '../../../src/ui/loading/HomeCinemaLoader';

const LETTERS = ['All', ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''), '#'];

type Mode = 'artists' | 'albums';

type ArtistTile = {
  key: string;
  name: string;
  trackCount: number;
  posterUri: string | null;
};

type AlbumTile = {
  key: string;
  title: string;
  artist: string;
  trackCount: number;
  posterUri: string | null;
};

/**
 * Music — Flutter artists/albums modes over catalog pages (not /browse).
 * Refresh uses music scan, not metadata-refresh.
 */
export default function MusicScreen() {
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const { width } = useWindowDimensions();
  const numColumns = BrowseGridMetrics.columnCount(width);
  const cross = BrowseGridMetrics.responsiveCrossExtent(width);
  const scale = BrowseGridMetrics.layoutScale(cross, width);
  const compact = width < BrowseGridMetrics.compactBreakpoint;
  const gutter = compact ? 10 : BrowseGridMetrics.gutter(scale);
  const gridPad = compact ? 12 : BrowseGridMetrics.gridPad(scale);
  const cellWidth =
    (width - gridPad * 2 - gutter * (numColumns - 1)) / numColumns;
  // Square artist portraits
  const tileH = cellWidth;

  const [mode, setMode] = useState<Mode>('artists');
  const [tracks, setTracks] = useState<CatalogItem[]>([]);
  const [letter, setLetter] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [masking, setMasking] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const client = getHomeCinemaClient();

  const load = useCallback(async (silent: boolean) => {
    if (!silent) setLoading(true);
    else setMasking(true);
    try {
      const rows = await loadCatalogItemsByCategory('music');
      setTracks(rows);
      setError(null);
    } catch (e) {
      if (!silent) setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
      setMasking(false);
    }
  }, []);

  useEffect(() => {
    const cancel = LibraryUiScheduler.afterPaintThenIdle(() => {
      void load(false);
    });
    return () => cancel();
  }, [load]);

  useEffect(() => {
    return CatalogRefreshBus.subscribe(() => {
      LibraryUiScheduler.afterPaintThenIdle(() => {
        void load(true);
      });
    });
  }, [load]);

  const posterOf = (items: CatalogItem[]): string | null => {
    for (const it of items) {
      const lk = rowPosterLocalKey(it);
      if (lk) return client.posterUrl(lk);
      const u = rowPosterUrl(it);
      if (u) return u;
    }
    return null;
  };

  const artists = useMemo(() => {
    const map = new Map<string, CatalogItem[]>();
    for (const t of tracks) {
      const k = musicArtistKeyFromItem(t);
      if (!map.has(k)) map.set(k, []);
      map.get(k)!.push(t);
    }
    const tiles: ArtistTile[] = [];
    for (const [name, list] of map) {
      if (!musicLetterMatchesName(name, letter)) continue;
      tiles.push({
        key: name,
        name,
        trackCount: list.length,
        posterUri: posterOf(list),
      });
    }
    tiles.sort((a, b) => a.name.localeCompare(b.name));
    return tiles;
  }, [tracks, letter, client]);

  const albums = useMemo(() => {
    const map = new Map<string, CatalogItem[]>();
    for (const t of tracks) {
      const artist = musicArtistKeyFromItem(t);
      const album = musicAlbumNameFromItem(t);
      const k = musicCompositeAlbumKey(artist, album);
      if (!map.has(k)) map.set(k, []);
      map.get(k)!.push(t);
    }
    const tiles: AlbumTile[] = [];
    for (const [key, list] of map) {
      const title = musicCompositeAlbumDisplayTitle(key);
      if (!musicLetterMatchesName(title, letter)) continue;
      tiles.push({
        key,
        title,
        artist: musicCompositeAlbumArtist(key),
        trackCount: list.length,
        posterUri: posterOf(list),
      });
    }
    tiles.sort((a, b) => a.title.localeCompare(b.title));
    return tiles;
  }, [tracks, letter, client]);

  if (loading && tracks.length === 0) {
    return (
      <View style={styles.center}>
        <HomeCinemaLoader accent={accent} />
      </View>
    );
  }

  if (error && tracks.length === 0) {
    return (
      <View style={styles.center}>
        <Text style={styles.error}>{error}</Text>
      </View>
    );
  }

  const data = mode === 'artists' ? artists : albums;

  return (
    <View style={styles.fill}>
      <View style={styles.seg}>
        {(['artists', 'albums'] as Mode[]).map((m) => (
          <Pressable
            key={m}
            onPress={() => {
              LibraryUserPriorityGate.bumpInteraction();
              setMode(m);
              setLetter(null);
            }}
            style={[
              styles.segBtn,
              mode === m && { backgroundColor: accent + '33', borderColor: accent },
            ]}
          >
            <Text
              style={[
                styles.segText,
                mode === m && { color: accent },
              ]}
            >
              {m === 'artists' ? 'Artists' : 'Albums'}
            </Text>
          </Pressable>
        ))}
      </View>
      <View style={styles.alphaRow}>
        {LETTERS.map((L) => {
          const active =
            (L === 'All' && !letter) || (letter != null && L === letter);
          return (
            <Pressable
              key={L}
              onPress={() => setLetter(L === 'All' ? null : L)}
              style={[
                styles.alphaChip,
                active && { backgroundColor: accent + '33', borderColor: accent },
              ]}
            >
              <Text
                style={[styles.alphaText, active && { color: accent }]}
              >
                {L}
              </Text>
            </Pressable>
          );
        })}
      </View>
      <MaskedContentHost masked={masking} accent={accent}>
        <FlatList
          key={`music-${mode}-cols-${numColumns}`}
          data={data as (ArtistTile | AlbumTile)[]}
          keyExtractor={(it) => it.key}
          numColumns={numColumns}
          contentContainerStyle={{
            paddingHorizontal: gridPad,
            paddingBottom: 48,
          }}
          columnWrapperStyle={
            numColumns > 1
              ? { gap: gutter, marginBottom: gutter }
              : undefined
          }
          ItemSeparatorComponent={
            numColumns === 1
              ? () => <View style={{ height: gutter }} />
              : undefined
          }
          ListEmptyComponent={
            <Text style={styles.empty}>No music for this filter.</Text>
          }
          renderItem={({ item }) => {
            const isArtist = mode === 'artists';
            const label = isArtist
              ? (item as ArtistTile).name
              : (item as AlbumTile).title;
            const sub = isArtist
              ? `${(item as ArtistTile).trackCount} tracks`
              : `${(item as AlbumTile).artist} · ${(item as AlbumTile).trackCount}`;
            return (
              <Pressable
                style={{
                  width: cellWidth,
                  borderWidth: 1,
                  borderColor: colors.border,
                  backgroundColor: colors.surface2,
                  overflow: 'hidden',
                }}
                onPress={() => {
                  if (isArtist) {
                    router.push({
                      pathname: '/music/artist',
                      params: { artist: (item as ArtistTile).name },
                    });
                  } else {
                    router.push({
                      pathname: '/music/artist',
                      params: {
                        artist: (item as AlbumTile).artist,
                        album: (item as AlbumTile).title,
                      },
                    });
                  }
                }}
              >
                {item.posterUri ? (
                  <Image
                    source={{ uri: item.posterUri }}
                    style={{ width: '100%', height: tileH }}
                    contentFit="cover"
                  />
                ) : (
                  <View
                    style={{
                      width: '100%',
                      height: tileH,
                      backgroundColor: colors.surface3,
                      alignItems: 'center',
                      justifyContent: 'center',
                    }}
                  >
                    <Text style={{ color: colors.onSurfaceVariant, fontSize: 28 }}>
                      {label.slice(0, 1)}
                    </Text>
                  </View>
                )}
                <Text
                  numberOfLines={2}
                  style={styles.caption}
                >
                  {label}
                </Text>
                <Text numberOfLines={1} style={styles.sub}>
                  {sub}
                </Text>
              </Pressable>
            );
          }}
        />
      </MaskedContentHost>
    </View>
  );
}

const styles = StyleSheet.create({
  fill: { flex: 1, backgroundColor: '#0A0C12' },
  center: { flex: 1, alignItems: 'center', justifyContent: 'center' },
  error: { color: '#E86B8A', padding: 24 },
  empty: { color: colors.onSurfaceVariant, padding: 24 },
  seg: {
    flexDirection: 'row',
    gap: 8,
    paddingHorizontal: 12,
    paddingTop: 8,
    alignItems: 'center',
  },
  segBtn: {
    minHeight: 40,
    paddingHorizontal: 14,
    borderRadius: 8,
    borderWidth: 1,
    borderColor: colors.border,
    alignItems: 'center',
    justifyContent: 'center',
  },
  segText: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_600SemiBold',
  },
  scan: { marginLeft: 'auto', minHeight: 44, justifyContent: 'center', paddingHorizontal: 8 },
  alphaRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    paddingHorizontal: 12,
    paddingVertical: 8,
    gap: 4,
  },
  alphaChip: {
    minWidth: 28,
    minHeight: 28,
    paddingHorizontal: 6,
    borderRadius: 4,
    borderWidth: 1,
    borderColor: colors.border,
    alignItems: 'center',
    justifyContent: 'center',
  },
  alphaText: {
    color: colors.onSurfaceVariant,
    fontSize: 11,
    fontFamily: 'Exo2_600SemiBold',
  },
  caption: {
    color: colors.onSurface,
    fontSize: 12,
    textAlign: 'center',
    padding: 6,
    fontFamily: 'Exo2_600SemiBold',
  },
  sub: {
    color: colors.onSurfaceVariant,
    fontSize: 11,
    textAlign: 'center',
    paddingBottom: 8,
  },
});
