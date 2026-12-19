import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { LinearGradient } from 'expo-linear-gradient';
import { useRouter } from 'expo-router';
import { getHomeCinemaClient } from '../../../src/api/homeCinemaClient';
import { ApiRequestQueue } from '../../../src/api/apiRequestQueue';
import { LibraryUiScheduler } from '../../../src/catalog/libraryUiScheduler';
import { HomeHubMetrics } from '../../../src/catalog/browseGridMetrics';
import { resolvePosterUri } from '../../../src/catalog/catalogImages';
import {
  collapseContinueWatchingByShow,
  type ContinueWatchingRow,
} from '../../../src/catalog/continueWatching';
import { warmBrowserPlaybackAssets } from '../../../src/playback/remuxWarmup';
import {
  SECTION_ACCENTS,
  colors,
  type LibrarySection,
} from '../../../src/theme/tokens';
import { useLibraryTheme } from '../../../src/theme/ThemeProvider';
import { HomeCinemaLoader } from '../../../src/ui/loading/HomeCinemaLoader';
import { CascadeReveal } from '../../../src/components/CascadeReveal';
import { useResponsiveLayout } from '../../../src/layout/useResponsiveLayout';
import { createImmichClientFromStore } from '../../../src/immich/immichClient';

type CollageItem = {
  uri: string | null;
  title: string;
  /** Optional fetch headers (Immich x-api-key). */
  headers?: Record<string, string>;
};

function compareIsoDesc(a: unknown, b: unknown): number {
  const as = typeof a === 'string' ? a : '';
  const bs = typeof b === 'string' ? b : '';
  if (as && bs) return bs.localeCompare(as);
  if (as) return -1;
  if (bs) return 1;
  return 0;
}

function immichAssetsFromSearch(j: Record<string, unknown>): { id: string; title: string }[] {
  const assetsBlock = j.assets;
  const itemsRaw =
    assetsBlock &&
    typeof assetsBlock === 'object' &&
    Array.isArray((assetsBlock as { items?: unknown }).items)
      ? ((assetsBlock as { items: unknown[] }).items)
      : Array.isArray(j.items)
        ? (j.items as unknown[])
        : [];
  const out: { id: string; title: string }[] = [];
  for (const raw of itemsRaw) {
    if (!raw || typeof raw !== 'object') continue;
    const a = raw as Record<string, unknown>;
    const id = String(a.id ?? '').trim();
    if (!id) continue;
    out.push({
      id,
      title: String(a.originalFileName ?? a.title ?? 'Photo'),
    });
  }
  return out;
}

type HubTile = {
  section: LibrarySection;
  href: string;
  label: string;
  countLabel: string;
  collage: CollageItem[];
};

function posterFromRow(row: Record<string, unknown>): string | null {
  return (
    resolvePosterUri(row) ||
    (typeof row.coverUrl === 'string' ? row.coverUrl : null)
  );
}

function pathKey(root: number, path: string): string {
  return `${root}:${path.replace(/\\/g, '/')}`;
}

function CollectionCollage({
  collage,
  accent,
  height,
}: {
  collage: CollageItem[];
  accent: string;
  height: number;
}) {
  const cells = [0, 1, 2, 3].map((i) => collage[i] ?? null);
  return (
    <View style={{ height, backgroundColor: colors.surface2 }}>
      <View style={{ flex: 1, flexDirection: 'row' }}>
        {[0, 1].map((i) => (
          <View key={i} style={{ flex: 1 }}>
            {cells[i]?.uri ? (
              <Image
                source={{
                  uri: cells[i]!.uri!,
                  headers: cells[i]!.headers,
                }}
                style={StyleSheet.absoluteFill}
                contentFit="cover"
              />
            ) : (
              <View
                style={[
                  StyleSheet.absoluteFill,
                  { backgroundColor: accent + (i === 0 ? '33' : '22') },
                ]}
              />
            )}
          </View>
        ))}
      </View>
      <View style={{ flex: 1, flexDirection: 'row' }}>
        {[2, 3].map((i) => (
          <View key={i} style={{ flex: 1 }}>
            {cells[i]?.uri ? (
              <Image
                source={{
                  uri: cells[i]!.uri!,
                  headers: cells[i]!.headers,
                }}
                style={StyleSheet.absoluteFill}
                contentFit="cover"
              />
            ) : (
              <View
                style={[
                  StyleSheet.absoluteFill,
                  { backgroundColor: accent + (i === 2 ? '28' : '18') },
                ]}
              />
            )}
          </View>
        ))}
      </View>
    </View>
  );
}

export default function HomeScreen() {
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const layout = useResponsiveLayout();
  const { width } = useWindowDimensions();
  const [rows, setRows] = useState<ContinueWatchingRow[]>([]);
  const [hubs, setHubs] = useState<HubTile[]>([]);
  const [loading, setLoading] = useState(true);
  const [cwBusy, setCwBusy] = useState(false);
  const warmCancelRef = useRef<(() => void) | null>(null);

  useEffect(() => {
    if (rows.length === 0) return;
    warmCancelRef.current?.();
    warmCancelRef.current = warmBrowserPlaybackAssets(
      rows.map((r) => ({
        root: r.root,
        path: r.path,
        thumbUri: r.thumbUri,
      })),
      { maxRemux: 3 }
    );
    return () => {
      warmCancelRef.current?.();
      warmCancelRef.current = null;
    };
  }, [rows]);
  const pad = layout.pagePad;
  const inner = Math.max(200, width - pad * 2);
  const cwCols = layout.isCompact ? 1 : 2;
  const tileW = HomeHubMetrics.fitItemWidth(
    HomeHubMetrics.cwThumbnailWidth,
    Math.min(
      HomeHubMetrics.cwThumbnailWidth,
      (inner - HomeHubMetrics.cwTileGap * (cwCols - 1)) / cwCols
    ),
    HomeHubMetrics.minCwTileWidth
  );
  const collectionCols = layout.isCompact ? 1 : layout.isExpanded ? 2 : 2;
  const collectionW = HomeHubMetrics.fitItemWidth(
    HomeHubMetrics.collectionTileWidth,
    Math.min(
      HomeHubMetrics.collectionTileWidth,
      Math.max(
        HomeHubMetrics.minCollectionTileWidth,
        (inner - HomeHubMetrics.collectionGap * (collectionCols - 1)) /
          collectionCols
      )
    ),
    HomeHubMetrics.minCollectionTileWidth
  );
  const collectionH = Math.round(
    HomeHubMetrics.collectionTileHeight *
      (collectionW / HomeHubMetrics.collectionTileWidth)
  );

  useEffect(() => {
    const cancel = LibraryUiScheduler.afterPaintThenIdle(() => {
      void (async () => {
        const client = getHomeCinemaClient();
        try {
          // Cap list for LCP/TBT — UI only shows ~24 tiles after collapse.
          const j = await client.libraryPlaybackProgressList(0, { limit: 48 });
          const list =
            (Array.isArray(j.entries) && j.entries) ||
            (Array.isArray(j.items) && j.items) ||
            [];
          const rawEntries = (list as Record<string, unknown>[]).filter(
            (e) => String(e.path ?? '')
          );
          // Collapse TV to one tile per show before enrich (matches Flutter).
          const collapsed = collapseContinueWatchingByShow(rawEntries);
          setRows(collapsed);
          setLoading(false);

          LibraryUiScheduler.afterPaintThenIdle(() => {
            void (async () => {
              if (ApiRequestQueue.isPlaybackActive) return;
              const metaByPath = new Map<string, Record<string, unknown>>();
              // Cap enrich — keep home interactive; chrome first.
              const toEnrich = collapsed.slice(0, 4);
              const concurrency = 1;
              let i = 0;
              const workers = Array.from({ length: concurrency }, async () => {
                while (i < toEnrich.length) {
                  if (ApiRequestQueue.isPlaybackActive) return;
                  const idx = i++;
                  const r = toEnrich[idx]!;
                  const bundle = await client.libraryItemDetailBundleSoft({
                    root: r.root,
                    path: r.path,
                    timeoutMs: 12_000,
                  });
                  if (!bundle) continue;
                  const meta =
                    (bundle.meta as Record<string, unknown>) ||
                    (bundle.item as Record<string, unknown>) ||
                    {};
                  metaByPath.set(pathKey(r.root, r.path), meta);
                }
              });
              await Promise.all(workers);
              if (metaByPath.size === 0) return;
              setRows(
                collapseContinueWatchingByShow(rawEntries, metaByPath)
              );
            })().catch(() => undefined);
          });
        } catch {
          setRows([]);
          setLoading(false);
        }

        LibraryUiScheduler.afterPaintThenIdle(() => {
          void (async () => {
            const defs: {
              section: LibrarySection;
              href: string;
              label: string;
              category?: string;
              photos?: boolean;
            }[] = [
              {
                section: 'movies',
                href: '/movies',
                label: 'Movies',
                category: 'movie',
              },
              { section: 'tv', href: '/tv', label: 'TV', category: 'tv' },
              {
                section: 'musicVideo',
                href: '/videos',
                label: 'Music videos',
                category: 'music_video',
              },
              {
                section: 'music',
                href: '/music',
                label: 'Music',
                category: 'music',
              },
              {
                section: 'photos',
                href: '/photos',
                label: 'Photos',
                photos: true,
              },
            ];
            const next: HubTile[] = [];
            for (const d of defs) {
              let collage: CollageItem[] = [];
              let count = 0;
              try {
                if (d.photos) {
                  const immich = await createImmichClientFromStore();
                  if (immich) {
                    const search = await immich.searchAssets({
                      size: 8,
                      recentFirst: true,
                    });
                    const assets = immichAssetsFromSearch(search).slice(0, 4);
                    const albums = await immich.albums().catch(() => [] as unknown[]);
                    count =
                      Array.isArray(albums) && albums.length > 0
                        ? albums.reduce((n: number, a) => {
                            const c =
                              a &&
                              typeof a === 'object' &&
                              typeof (a as { assetCount?: unknown }).assetCount ===
                                'number'
                                ? (a as { assetCount: number }).assetCount
                                : 0;
                            return n + c;
                          }, 0)
                        : assets.length;
                    const headers = { 'x-api-key': immich.apiKey };
                    collage = assets.map((a) => ({
                      uri: immich.thumbnailUrl(a.id),
                      title: a.title,
                      headers,
                    }));
                    // Fallback: album covers when search returns nothing.
                    if (collage.length === 0 && Array.isArray(albums)) {
                      for (const raw of albums) {
                        if (!raw || typeof raw !== 'object') continue;
                        const a = raw as Record<string, unknown>;
                        const cover =
                          typeof a.albumThumbnailAssetId === 'string'
                            ? a.albumThumbnailAssetId
                            : null;
                        if (!cover) continue;
                        collage.push({
                          uri: immich.thumbnailUrl(cover),
                          title: String(a.albumName ?? a.name ?? 'Album'),
                          headers,
                        });
                        if (collage.length >= 4) break;
                      }
                    }
                  }
                } else if (d.category) {
                  const samples = await client.libraryCatalogCollageSamples({
                    category: d.category,
                    limit: 4,
                  });
                  const items =
                    (Array.isArray(samples.items) && samples.items) ||
                    (Array.isArray(samples.rows) && samples.rows) ||
                    [];
                  count =
                    typeof samples.total === 'number'
                      ? samples.total
                      : typeof samples.itemCount === 'number'
                        ? samples.itemCount
                        : (items as unknown[]).length;
                  collage = (items as Record<string, unknown>[])
                    .slice(0, 4)
                    .map((it) => ({
                      uri: posterFromRow(it),
                      title: String(
                        it.album ?? it.tvShowTitle ?? it.title ?? ''
                      ),
                    }));
                }
              } catch {
                /* hub tile still navigable */
              }
              next.push({
                section: d.section,
                href: d.href,
                label: d.label,
                countLabel:
                  d.photos && count > 0
                    ? `${count.toLocaleString()} photo${count === 1 ? '' : 's'}`
                    : count > 0
                      ? `${count.toLocaleString()} title${count === 1 ? '' : 's'}`
                      : 'Open',
                collage,
              });
            }
            setHubs(next);
          })();
        });
      })();
    });
    return () => cancel();
  }, []);

  const reloadCw = async () => {
    const client = getHomeCinemaClient();
    const j = await client.libraryPlaybackProgressList(0, { limit: 48 });
    const list =
      (Array.isArray(j.entries) && j.entries) ||
      (Array.isArray(j.items) && j.items) ||
      [];
    setRows(
      collapseContinueWatchingByShow(list as Record<string, unknown>[])
    );
  };

  const syncFromJellyfin = async () => {
    setCwBusy(true);
    try {
      await getHomeCinemaClient().libraryPlaybackProgressJellyfinImport();
      await reloadCw();
    } catch {
      /* server may be unconfigured */
    } finally {
      setCwBusy(false);
    }
  };

  const clearAllCw = async () => {
    setCwBusy(true);
    try {
      await getHomeCinemaClient().libraryPlaybackProgressClear();
      setRows([]);
    } catch {
      try {
        await getHomeCinemaClient().libraryPlaybackProgressMarkUnplayed(
          rows.map((r) => ({ root: r.root, path: r.path }))
        );
        setRows([]);
      } catch {
        /* ignore */
      }
    } finally {
      setCwBusy(false);
    }
  };

  const tiles = useMemo(
    () =>
      rows.map((r, index) => {
        const thumb = r.thumbUri;
        const progress =
          r.durationSec && r.durationSec > 0
            ? Math.min(1, r.positionSec / r.durationSec)
            : 0;
        const h =
          HomeHubMetrics.cwThumbnailHeight *
          (tileW / HomeHubMetrics.cwThumbnailWidth);
        return (
          <CascadeReveal
            key={`${r.root}:${r.path}`}
            index={index}
            generation={`cw-${rows.length}`}
          >
          <Pressable
            style={{ width: tileW }}
            onPress={() =>
              router.push({
                pathname: '/item/[path]',
                params: { path: r.path, root: String(r.root) },
              })
            }
          >
            <View
              style={{
                width: tileW,
                height: h,
                borderRadius: HomeHubMetrics.tileRadius,
                overflow: 'hidden',
                backgroundColor: colors.surface3,
              }}
            >
              {thumb ? (
                <Image
                  source={{ uri: thumb }}
                  style={StyleSheet.absoluteFill}
                  contentFit="cover"
                />
              ) : (
                <View
                  style={[
                    StyleSheet.absoluteFill,
                    { alignItems: 'center', justifyContent: 'center' },
                  ]}
                >
                  <Text style={{ color: colors.onSurfaceVariant, fontSize: 28 }}>
                    ▶
                  </Text>
                </View>
              )}
              <LinearGradient
                colors={['transparent', 'rgba(10,12,18,0.75)']}
                style={{
                  position: 'absolute',
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: '45%',
                }}
              />
              <View
                style={{
                  position: 'absolute',
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: HomeHubMetrics.progressBarHeight,
                  backgroundColor: 'rgba(0,0,0,0.45)',
                }}
              >
                <View
                  style={{
                    width: `${progress * 100}%`,
                    height: '100%',
                    backgroundColor: accent,
                  }}
                />
              </View>
            </View>
            <Text
              numberOfLines={2}
              style={{
                color: colors.onSurface,
                fontSize: HomeHubMetrics.bodyTitleSize * 0.75,
                fontFamily: 'Exo2_600SemiBold',
                marginTop: HomeHubMetrics.cwCaptionGap / 2,
              }}
            >
              {r.title}
            </Text>
            <Text
              numberOfLines={2}
              style={{
                color: colors.onSurfaceVariant,
                fontSize: HomeHubMetrics.bodySubtitleSize * 0.7,
                marginTop: 2,
              }}
            >
              {r.subtitle}
            </Text>
          </Pressable>
          </CascadeReveal>
        );
      }),
    [rows, tileW, accent, router]
  );

  const collectionsBlock = (
    <>
      <Text style={styles.section}>Collections</Text>
      <View style={styles.wrap}>
        {hubs.length === 0 ? (
          <Text style={styles.empty}>Loading collections…</Text>
        ) : (
          hubs.map((h, index) => {
            const a = SECTION_ACCENTS[h.section];
            return (
              <CascadeReveal
                key={h.href}
                index={index}
                generation={`hub-${hubs.length}`}
              >
              <Pressable
                style={{
                  width: collectionW,
                  height: collectionH,
                  borderRadius: HomeHubMetrics.tileRadius,
                  overflow: 'hidden',
                  borderWidth: 1,
                  borderColor: a + '55',
                }}
                onPress={() => router.replace(h.href as never)}
              >
                <CollectionCollage
                  collage={h.collage}
                  accent={a}
                  height={collectionH}
                />
                <LinearGradient
                  colors={['transparent', 'rgba(10,12,18,0.55)', 'rgba(10,12,18,0.92)']}
                  style={styles.cardScrim}
                />
                <View style={styles.cardLabel}>
                  <Text
                    style={[
                      styles.cardTitle,
                      {
                        color: '#fff',
                        fontSize: layout.isCompact
                          ? HomeHubMetrics.compactCollectionTitleSize
                          : 28,
                      },
                    ]}
                  >
                    {h.label}
                  </Text>
                  <Text style={styles.cardCount}>{h.countLabel}</Text>
                </View>
              </Pressable>
              </CascadeReveal>
            );
          })
        )}
      </View>
    </>
  );

  return (
    <ScrollView
      contentContainerStyle={{
        paddingHorizontal: pad,
        paddingTop: 16,
        paddingBottom: 80,
      }}
    >
      <Text style={StyleSheet.flatten([styles.brand, { color: accent }])}>
        Home Cinema
      </Text>
      {collectionsBlock}
      <View style={styles.cwHeader}>
        <Text style={[styles.section, { marginBottom: 0 }]}>
          Continue watching
        </Text>
        <View style={styles.cwActions}>
          <Pressable onPress={() => void syncFromJellyfin()} disabled={cwBusy}>
            <Text style={[styles.cwLink, { color: accent }]}>
              Sync from Jellyfin
            </Text>
          </Pressable>
          {rows.length > 0 ? (
            <Pressable onPress={() => void clearAllCw()} disabled={cwBusy}>
              <Text style={[styles.cwLink, { color: accent }]}>Clear all</Text>
            </Pressable>
          ) : null}
        </View>
      </View>
      {loading ? (
        <HomeCinemaLoader accent={accent} />
      ) : rows.length === 0 ? (
        <Text style={styles.empty}>Nothing in progress yet.</Text>
      ) : (
        <View style={[styles.wrap, { marginTop: 16, gap: HomeHubMetrics.cwTileGap }]}>{tiles}</View>
      )}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  brand: {
    fontFamily: 'Oxanium_700Bold',
    fontSize: 28,
    marginBottom: 8,
  },
  section: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_700Bold',
    fontSize: 26,
    marginBottom: 16,
  },
  empty: { color: colors.onSurfaceVariant, fontFamily: 'Exo2_400Regular' },
  wrap: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: HomeHubMetrics.collectionGap,
  },
  cardScrim: {
    ...StyleSheet.absoluteFill,
  },
  cardLabel: {
    position: 'absolute',
    left: 16,
    right: 16,
    bottom: 14,
  },
  cardTitle: {
    fontFamily: 'Oxanium_700Bold',
    fontSize: 28,
  },
  cardCount: {
    color: 'rgba(232,234,237,0.85)',
    fontFamily: 'Exo2_400Regular',
    fontSize: 14,
    marginTop: 2,
  },
  cwHeader: {
    marginTop: 28,
    flexDirection: 'row',
    flexWrap: 'wrap',
    alignItems: 'baseline',
    justifyContent: 'space-between',
    gap: 12,
  },
  cwActions: { flexDirection: 'row', gap: 16 },
  cwLink: {
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 13,
  },
});
