import React, { useEffect, useLayoutEffect, useMemo, useState } from 'react';
import {
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { useLocalSearchParams, useNavigation, useRouter } from 'expo-router';
import { getHomeCinemaClient } from '../../src/api/homeCinemaClient';
import {
  loadMusicTracksForArtist,
  type CatalogItem,
} from '../../src/catalog/lazyCatalogByCategory';
import {
  musicAlbumNameFromItem,
} from '../../src/catalog/musicLibraryPath';
import {
  musicAlbumDisplayYear,
  musicArtistMbidForTracks,
  musicArtistPortraitUri,
  richestPosterSample,
  resolvePosterUri,
} from '../../src/catalog/catalogImages';
import { rowPath, rowRoot, rowTitle } from '../../src/catalog/browseCommon';
import { LibraryUiScheduler } from '../../src/catalog/libraryUiScheduler';
import { musicPlaybackController } from '../../src/playback/musicPlaybackController';
import { colors, spacing } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';
import { HomeCinemaLoader } from '../../src/ui/loading/HomeCinemaLoader';
import { safeGoBack } from '../../src/navigation/safeGoBack';

const MAX_TILE = 220;
const GUTTER = 12;
const MUSIC_LIBRARY = '/(library)/music';

function dismissArtist(router: ReturnType<typeof useRouter>) {
  safeGoBack(router, MUSIC_LIBRARY);
}

/** Flutter MusicArtistScreen — hero + tiled albums + expandable track list. */
export default function MusicArtistScreen() {
  const { artist, album } = useLocalSearchParams<{
    artist: string;
    album?: string;
  }>();
  const artistName = decodeURIComponent(String(artist ?? ''));
  const albumParam = album ? decodeURIComponent(String(album)) : null;
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const navigation = useNavigation();
  const { width } = useWindowDimensions();
  const [tracks, setTracks] = useState<CatalogItem[]>([]);
  const [loading, setLoading] = useState(true);
  const [bio, setBio] = useState<string | null>(null);
  const [portrait, setPortrait] = useState<string | null>(null);
  const [selectedAlbum, setSelectedAlbum] = useState<string | null>(albumParam);

  const pad = Math.min(24, spacing.detailHeroH);
  const usable = Math.max(200, width - pad * 2);
  const nCols = Math.max(1, Math.floor((usable + GUTTER) / (MAX_TILE + GUTTER)));
  const tileW = (usable - GUTTER * (nCols - 1)) / nCols;

  useEffect(() => {
    const cancel = LibraryUiScheduler.afterSelectionTransition(() => {
      void (async () => {
        try {
          const all = await loadMusicTracksForArtist(artistName);
          const mine = all;
          setTracks(mine);
          const mbid = musicArtistMbidForTracks(mine);
          let meta: Record<string, unknown> | null = null;
          if (mbid) {
            try {
              meta = await getHomeCinemaClient().libraryMusicArtistMeta({
                artistMbid: mbid,
              });
              if (typeof meta.description === 'string') {
                setBio(meta.description);
              }
            } catch {
              /* optional */
            }
          }
          setPortrait(musicArtistPortraitUri(mine, meta));
        } catch {
          setTracks([]);
        } finally {
          setLoading(false);
        }
      })();
    });
    return () => cancel();
  }, [artistName]);

  const byAlbum = useMemo(() => {
    const map = new Map<string, CatalogItem[]>();
    for (const t of tracks) {
      const a = musicAlbumNameFromItem(t);
      if (!map.has(a)) map.set(a, []);
      map.get(a)!.push(t);
    }
    for (const list of map.values()) {
      list.sort((a, b) => {
        const ta =
          typeof a.trackNumber === 'number' ? a.trackNumber : 9999;
        const tb =
          typeof b.trackNumber === 'number' ? b.trackNumber : 9999;
        if (ta !== tb) return ta - tb;
        return rowTitle(a).localeCompare(rowTitle(b));
      });
    }
    return map;
  }, [tracks]);

  const albumNames = useMemo(() => {
    const names = [...byAlbum.keys()].sort((a, b) => a.localeCompare(b));
    if (albumParam && names.includes(albumParam)) {
      return [albumParam, ...names.filter((n) => n !== albumParam)];
    }
    return names;
  }, [byAlbum, albumParam]);

  // Refresh / deep-link has empty stack history — default header back vanishes.
  useLayoutEffect(() => {
    navigation.setOptions({
      title: 'Artist',
      headerLeft: () => (
        <Pressable
          onPress={() => dismissArtist(router)}
          hitSlop={12}
          accessibilityRole="button"
          accessibilityLabel="Back"
          style={{ paddingHorizontal: 4, paddingVertical: 8 }}
        >
          <Text style={{ color: accent, fontSize: 16 }}>‹ Back</Text>
        </Pressable>
      ),
    });
  }, [navigation, router, accent]);

  if (loading) {
    return (
      <View style={styles.center}>
        <HomeCinemaLoader accent={accent} />
      </View>
    );
  }

  const selectedTracks = selectedAlbum
    ? byAlbum.get(selectedAlbum) ?? []
    : [];

  return (
    <ScrollView
      contentContainerStyle={{
        paddingHorizontal: pad,
        paddingTop: 12,
        paddingBottom: 120,
      }}
    >
      <View style={styles.hero}>
        {portrait ? (
          <Image source={{ uri: portrait }} style={styles.portrait} contentFit="cover" />
        ) : (
          <View style={[styles.portrait, styles.portraitEmpty]}>
            <Text style={{ color: colors.onSurfaceVariant, fontSize: 36 }}>
              {artistName.slice(0, 1)}
            </Text>
          </View>
        )}
        <View style={{ flex: 1, gap: 8 }}>
          <Text style={styles.title}>{artistName}</Text>
          {bio ? (
            <Text numberOfLines={4} style={styles.bio}>
              {bio}
            </Text>
          ) : null}
          <Pressable
            style={[styles.playAll, { backgroundColor: accent }]}
            onPress={() => void musicPlaybackController.playArtist(artistName, tracks)}
          >
            <Text style={styles.playAllText}>
              Play all ({tracks.length} track{tracks.length === 1 ? '' : 's'})
            </Text>
          </Pressable>
        </View>
      </View>

      <Text style={styles.section}>Albums</Text>
      <View style={styles.wrap}>
        {albumNames.map((name) => {
          const list = byAlbum.get(name) ?? [];
          const sample = richestPosterSample(list);
          const art = resolvePosterUri(sample);
          const year = musicAlbumDisplayYear(list);
          const selected = selectedAlbum === name;
          return (
            <Pressable
              key={name}
              style={{
                width: tileW,
                marginBottom: GUTTER,
                borderWidth: selected ? 2 : 1,
                borderColor: selected ? accent : colors.border,
                backgroundColor: colors.surface2,
              }}
              onPress={() =>
                setSelectedAlbum((cur) => (cur === name ? null : name))
              }
            >
              {art ? (
                <Image
                  source={{ uri: art }}
                  style={{ width: '100%', aspectRatio: 1 }}
                  contentFit="cover"
                />
              ) : (
                <View
                  style={{
                    width: '100%',
                    aspectRatio: 1,
                    backgroundColor: colors.surface3,
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  <Text style={{ color: colors.onSurfaceVariant, fontSize: 28 }}>
                    {name.slice(0, 1)}
                  </Text>
                </View>
              )}
              <View style={styles.tileFabRow}>
                <Text numberOfLines={2} style={styles.tileTitle}>
                  {name}
                </Text>
                <Pressable
                  style={[styles.fab, { backgroundColor: accent }]}
                  onPress={(e) => {
                    e?.stopPropagation?.();
                    void musicPlaybackController.playAlbum(
                      artistName,
                      name,
                      list,
                      0
                    );
                  }}
                >
                  <Text style={styles.fabText}>▶</Text>
                </Pressable>
              </View>
              <Text style={styles.tileSub}>
                {[year, `${list.length} tracks`].filter(Boolean).join(' · ')}
              </Text>
            </Pressable>
          );
        })}
      </View>

      {selectedAlbum ? (
        <View style={styles.trackBlock}>
          <Text style={[styles.section, { color: accent }]}>
            {selectedAlbum}
          </Text>
          {selectedTracks.map((t, i) => (
            <Pressable
              key={rowPath(t) || i}
              style={styles.track}
              onPress={() =>
                void musicPlaybackController.playAlbum(
                  artistName,
                  selectedAlbum,
                  selectedTracks,
                  i
                )
              }
            >
              <Text style={styles.trackNum}>{i + 1}</Text>
              <Text style={styles.trackTitle} numberOfLines={1}>
                {rowTitle(t)}
              </Text>
              <Pressable
                onPress={() =>
                  router.push({
                    pathname: '/item/[path]',
                    params: {
                      path: rowPath(t),
                      root: String(rowRoot(t)),
                      silo: 'music',
                    },
                  })
                }
              >
                <Text style={{ color: colors.onSurfaceVariant, fontSize: 12 }}>
                  Details
                </Text>
              </Pressable>
            </Pressable>
          ))}
        </View>
      ) : null}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  center: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    backgroundColor: '#0A0C12',
  },
  hero: { flexDirection: 'row', gap: 16, marginBottom: 24 },
  portrait: {
    width: 108,
    height: 108,
    borderRadius: 0,
    backgroundColor: colors.surface3,
  },
  portraitEmpty: { alignItems: 'center', justifyContent: 'center' },
  title: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_700Bold',
    fontSize: 26,
  },
  bio: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_400Regular',
    lineHeight: 18,
    fontSize: 13,
  },
  playAll: {
    alignSelf: 'flex-start',
    minHeight: 44,
    paddingHorizontal: 16,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
  },
  playAllText: {
    color: '#0A0C12',
    fontFamily: 'Exo2_600SemiBold',
  },
  section: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_600SemiBold',
    fontSize: 18,
    marginBottom: 12,
  },
  wrap: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: GUTTER,
  },
  tileFabRow: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    paddingHorizontal: 8,
    paddingTop: 8,
    gap: 6,
  },
  tileTitle: {
    flex: 1,
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 13.5,
  },
  fab: {
    width: 32,
    height: 32,
    borderRadius: 16,
    alignItems: 'center',
    justifyContent: 'center',
  },
  fabText: { color: '#0A0C12', fontSize: 12 },
  tileSub: {
    color: colors.onSurfaceVariant,
    fontSize: 12,
    paddingHorizontal: 8,
    paddingBottom: 10,
  },
  trackBlock: { marginTop: 20 },
  track: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    paddingVertical: 12,
    borderBottomWidth: StyleSheet.hairlineWidth,
    borderBottomColor: colors.border,
  },
  trackNum: {
    width: 28,
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_600SemiBold',
  },
  trackTitle: {
    flex: 1,
    color: colors.onSurface,
    fontFamily: 'Exo2_400Regular',
  },
});
