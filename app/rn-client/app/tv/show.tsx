import React, { useCallback, useEffect, useMemo, useState } from 'react';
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
import { useLocalSearchParams, useRouter } from 'expo-router';
import { getHomeCinemaClient } from '../../src/api/homeCinemaClient';
import {
  libraryBrowseResponseLooksValid,
  libraryBrowseSearchKey,
  parseLibraryBrowseRows,
  pickTvBrowseHub,
  rowPath,
  rowRoot,
  rowTitle,
  tvHubEpisodes,
  type CatalogRow,
} from '../../src/catalog/browseCommon';
import {
  bestTvShowOverviewFromEpisodes,
} from '../../src/catalog/tvEpisodeDisplay';
import {
  resolveBackdropUri,
  resolveLogoUri,
  resolvePosterUri,
  seasonPosterUriForSeason,
} from '../../src/catalog/catalogImages';
import {
  tvEpisodeNumberFromItem,
  tvSeasonSortKeyFromItem,
} from '../../src/catalog/tvSeasonEpisode';
import { PlaybackProgressIndex } from '../../src/catalog/playbackWatchStatus';
import { LibraryUiScheduler } from '../../src/catalog/libraryUiScheduler';
import { InteractionPauseController } from '../../src/catalog/interactionPauseController';
import { LibraryUserPriorityGate } from '../../src/catalog/libraryUserPriorityGate';
import {
  cascadeStaggerMs,
  TvSeasonMotion,
  type SeasonTransitionPhase,
} from '../../src/navigation/tvSeasonMotion';
import { LibraryMotion } from '../../src/navigation/libraryMotion';
import { colors, spacing } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';
import { HomeCinemaLoader } from '../../src/ui/loading/HomeCinemaLoader';
import { TvHubSeasonTabs } from '../../src/components/tv/TvHubSeasonTabs';
import {
  TvHubEpisodeTile,
  episodeGridMetrics,
} from '../../src/components/tv/TvHubEpisodeTile';
import {
  ItemOverflowMenu,
  type OverflowAction,
} from '../../src/components/menus/ItemOverflowMenu';
import { WatchStatusThumbnailOverlay } from '../../src/components/WatchStatusThumbnailOverlay';
import { AppChrome } from '../../src/components/AppChrome';
import { BreadcrumbTrail } from '../../src/components/BreadcrumbTrail';
import { useResponsiveLayout } from '../../src/layout/useResponsiveLayout';
import { TvEpisodeGridMetrics } from '../../src/layout/breakpoints';

/**
 * Flutter TvShowHubScreen — hero, season poster-tabs, cascade episode list.
 */
export default function TvShowHubScreen() {
  const { title, root, folderTitle } = useLocalSearchParams<{
    title: string;
    root?: string;
    /** Catalog/folder show name when TMDB title differs (punctuation, etc.). */
    folderTitle?: string;
  }>();
  const showTitle = (() => {
    const raw = String(title ?? 'Show');
    try {
      return decodeURIComponent(raw);
    } catch {
      return raw;
    }
  })();
  const folderShowTitle = (() => {
    const raw = folderTitle != null ? String(folderTitle) : '';
    if (!raw.trim()) return null;
    try {
      return decodeURIComponent(raw);
    } catch {
      return raw;
    }
  })();
  const rootId = Number(root ?? 0) || 0;
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const client = getHomeCinemaClient();

  const [episodes, setEpisodes] = useState<CatalogRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [selectedSeason, setSelectedSeason] = useState<number | null>(null);
  const [contentSeason, setContentSeason] = useState<number | null>(null);
  const [phase, setPhase] = useState<SeasonTransitionPhase>('idle');
  const [seasonOverview, setSeasonOverview] = useState<string | null>(null);
  const [statusMsg, setStatusMsg] = useState<string | null>(null);
  const [progressIndex, setProgressIndex] = useState(
    () => PlaybackProgressIndex.fromEntries([])
  );
  const layout = useResponsiveLayout();
  const { width: windowW } = useWindowDimensions();
  const heroH = Math.min(
    layout.isCompact ? 280 : 520,
    Math.max(layout.isCompact ? 180 : 280, windowW * (9 / 16) * (layout.isCompact ? 0.55 : 0.72))
  );
  const detailPad = layout.detailPad;

  const loadEpisodes = useCallback(async () => {
    // Prefer folder/catalog title for search — TMDB titles often include
    // punctuation (":") that the on-disk hub title omits.
    const searchCandidates = [folderShowTitle, showTitle]
      .map((t) => (t ?? '').trim())
      .filter((t) => t.length >= 2);
    const searchQ =
      searchCandidates
        .map((t) => libraryBrowseSearchKey(t))
        .find((k) => k.length >= 2) ?? showTitle;

    const raw = await client.libraryBrowse({
      category: 'tv',
      searchQuery: searchQ,
      slim: false,
      limit: 30,
      letter: 'all',
    });
    if (!libraryBrowseResponseLooksValid(raw)) {
      throw new Error('TV browse failed');
    }
    const hubs = parseLibraryBrowseRows(raw);
    const match = pickTvBrowseHub(hubs, folderShowTitle, showTitle);
    let eps = match ? tvHubEpisodes(match) : [];
    if (eps.length === 0 && match && rowPath(match)) eps = [match];
    eps.sort((a, b) => {
      const sa = tvSeasonSortKeyFromItem(a);
      const sb = tvSeasonSortKeyFromItem(b);
      if (sa !== sb) return sa - sb;
      const ea = tvEpisodeNumberFromItem(a) ?? 9999;
      const eb = tvEpisodeNumberFromItem(b) ?? 9999;
      if (ea !== eb) return ea - eb;
      return rowTitle(a).localeCompare(rowTitle(b));
    });
    setEpisodes(eps);
    const seasons = [...new Set(eps.map(tvSeasonSortKeyFromItem))].sort(
      (a, b) => a - b
    );
    const first = seasons[0] ?? 1;
    setSelectedSeason(first);
    setContentSeason(first);
    return eps;
  }, [client, showTitle, folderShowTitle]);

  useEffect(() => {
    LibraryUserPriorityGate.bumpInteraction();
    InteractionPauseController.pauseUntilSettled(
      'route',
      LibraryMotion.forwardMs
    );
    // Primary hub content — must not share a cancelled selection wait with
    // secondary fetches (progress / season info).
    const cancel = LibraryUiScheduler.afterSelectionTransition(() => {
      void LibraryUserPriorityGate.runWithUserBusy(async () => {
        try {
          await loadEpisodes();
          setError(null);
        } catch (e) {
          setError(e instanceof Error ? e.message : String(e));
        } finally {
          setLoading(false);
        }
      });
    });
    return () => cancel();
  }, [loadEpisodes]);

  useEffect(() => {
    let cancelled = false;
    // Secondary: watch progress after paint + idle (interaction-first).
    const cancel = LibraryUiScheduler.afterPaintThenIdle(() => {
      void (async () => {
        try {
          const j = await client.libraryPlaybackProgressList(0, { limit: 200 });
          const list =
            (Array.isArray(j.entries) && j.entries) ||
            (Array.isArray(j.items) && j.items) ||
            [];
          if (!cancelled) {
            setProgressIndex(
              PlaybackProgressIndex.fromEntries(
                list as Record<string, unknown>[]
              )
            );
          }
        } catch {
          /* offline */
        }
      })();
    });
    return () => {
      cancelled = true;
      cancel();
    };
  }, [client]);

  const seasons = useMemo(() => {
    const set = new Set(episodes.map(tvSeasonSortKeyFromItem));
    return [...set].sort((a, b) => a - b);
  }, [episodes]);

  const seriesSample = useMemo(() => {
    for (const ep of episodes) {
      if (resolvePosterUri(ep) || resolveLogoUri(ep) || resolveBackdropUri(ep)) {
        return ep;
      }
    }
    return episodes[0] ?? null;
  }, [episodes]);

  const showOverview = useMemo(
    () => bestTvShowOverviewFromEpisodes(episodes),
    [episodes]
  );

  const tmdbId = useMemo(() => {
    for (const ep of episodes) {
      const id = ep.tmdbId ?? ep.tmdbTvId;
      if (typeof id === 'number' && id > 0) return id;
      if (typeof id === 'string' && /^\d+$/.test(id)) return id;
    }
    return null;
  }, [episodes]);

  const contentEpisodes = useMemo(() => {
    if (contentSeason == null) return [];
    return episodes.filter(
      (ep) => tvSeasonSortKeyFromItem(ep) === contentSeason
    );
  }, [episodes, contentSeason]);

  const stagger = cascadeStaggerMs(contentEpisodes.length);

  useEffect(() => {
    if (contentSeason == null || tmdbId == null) {
      setSeasonOverview(null);
      return;
    }
    let cancelled = false;
    const cancel = LibraryUiScheduler.afterSelectionTransition(() => {
      void (async () => {
        try {
          const j = await client.tvSeasonInfo({
            root: rootId,
            tmdbId,
            season: contentSeason,
          });
          if (cancelled) return;
          setSeasonOverview(
            typeof j.overview === 'string' && j.overview.trim()
              ? j.overview.trim()
              : null
          );
        } catch {
          if (!cancelled) setSeasonOverview(null);
        }
      })();
    });
    return () => {
      cancelled = true;
      cancel();
    };
  }, [contentSeason, tmdbId, client, rootId]);

  const onSeasonSelect = (sk: number) => {
    if (sk === selectedSeason) return;
    LibraryUserPriorityGate.bumpInteraction();
    InteractionPauseController.pauseUntilSettled('user', LibraryMotion.forwardMs);
    // Instant season swap — no fade/cascade timers (interaction-first).
    setSelectedSeason(sk);
    setContentSeason(sk);
    setPhase('idle');
  };

  const markItems = async (
    items: CatalogRow[],
    mode: 'played' | 'unplayed'
  ) => {
    const payload = items
      .map((ep) => ({
        root: rowRoot(ep) || rootId,
        path: rowPath(ep),
      }))
      .filter((x) => x.path);
    if (!payload.length) return;
    try {
      if (mode === 'played') {
        await client.libraryPlaybackProgressMarkPlayed(payload);
        setStatusMsg('Marked played');
      } else {
        await client.libraryPlaybackProgressMarkUnplayed(payload);
        setStatusMsg('Marked unplayed');
      }
    } catch (e) {
      setStatusMsg(e instanceof Error ? e.message.slice(0, 60) : 'err');
    }
    setTimeout(() => setStatusMsg(null), 2000);
  };

  const hubOverflow: OverflowAction[] = [
    {
      id: 'mark-show',
      label: 'Mark show played',
      onPress: () => void markItems(episodes, 'played'),
    },
    {
      id: 'refresh',
      label: 'Refresh episodes',
      onPress: () => {
        setLoading(true);
        void loadEpisodes()
          .catch((e) =>
            setError(e instanceof Error ? e.message : String(e))
          )
          .finally(() => setLoading(false));
      },
    },
    {
      id: 'rematch',
      label: 'Rematch show…',
      onPress: () => {
        const first = episodes[0];
        if (!first) return;
        router.push({
          pathname: '/item/[path]',
          params: {
            path: rowPath(first),
            root: String(rowRoot(first) || rootId),
            silo: 'tv',
          },
        });
      },
    },
  ];

  const showProgress = progressIndex.displayForShow(episodes, rootId);
  const epGap = TvEpisodeGridMetrics.gapForWidth(windowW);
  const { cardWidth } = episodeGridMetrics(windowW, detailPad, epGap);

  if (loading) {
    return (
      <View style={styles.fill}>
        <AppChrome title="TV" accent={accent} />
        <View style={styles.center}>
          <HomeCinemaLoader accent={accent} />
        </View>
      </View>
    );
  }

  const backdrop = resolveBackdropUri(seriesSample);
  const logo = resolveLogoUri(seriesSample);
  const poster = resolvePosterUri(seriesSample);
  const vote =
    typeof seriesSample?.voteAverage === 'number'
      ? seriesSample.voteAverage.toFixed(1)
      : null;
  const firstPlayable = contentEpisodes[0] ?? episodes[0];

  const playEpisode = (
    ep: CatalogRow,
    mode: 'direct' | 'remux' | 'cast' | 'auto'
  ) => {
    const path = rowPath(ep);
    const r = rowRoot(ep) || rootId;
    if (!path) return;
    if (mode === 'cast') {
      router.push({
        pathname: '/cast',
        params: { path, root: String(r), title: showTitle },
      });
      return;
    }
    router.push({
      pathname: '/player/[path]',
      params: {
        path,
        root: String(r),
        ...(mode === 'auto' ? {} : { mode }),
      },
    });
  };

  return (
    <View style={styles.fill}>
      <AppChrome title="TV" accent={accent} />
      <BreadcrumbTrail
        crumbs={[
          { label: 'TV', onPress: () => router.push('/tv' as never) },
          { label: showTitle },
        ]}
        accent={accent}
      />
      <ScrollView contentContainerStyle={styles.page}>
      <View style={[styles.heroWrap, { height: heroH }]}>
        {backdrop ? (
          <Image
            source={{ uri: backdrop }}
            style={styles.backdrop}
            contentFit="cover"
          />
        ) : (
          <View style={[styles.backdrop, { backgroundColor: colors.surface3 }]} />
        )}
        <LinearGradient
          colors={[
            'rgba(10,12,18,0.15)',
            'rgba(10,12,18,0.55)',
            'rgba(10,12,18,1)',
          ]}
          locations={[0.35, 0.72, 1]}
          style={styles.heroVignette}
        />
        <View style={[styles.heroContent, { padding: detailPad, paddingBottom: 28 }]}>
          {logo ? (
            <Image source={{ uri: logo }} style={styles.logo} contentFit="contain" />
          ) : (
            <Text style={styles.title}>{showTitle}</Text>
          )}
          <View style={styles.heroActions}>
            <ItemOverflowMenu actions={hubOverflow} accent={accent} />
          </View>
        </View>
      </View>

      <View
        style={[
          styles.metaStrip,
          {
            paddingHorizontal: detailPad,
            flexDirection: layout.isCompact ? 'column' : 'row',
            alignItems: layout.isCompact ? 'stretch' : 'flex-start',
          },
        ]}
      >
        <View
          style={[
            styles.metaPosterWrap,
            layout.isCompact && styles.metaPosterCompact,
          ]}
        >
          {poster ? (
            <Image
              source={{ uri: poster }}
              style={[
                styles.metaPoster,
                layout.isCompact && styles.metaPosterCompact,
              ]}
              contentFit="cover"
            />
          ) : (
            <View
              style={[
                styles.metaPoster,
                styles.emptyBox,
                layout.isCompact && styles.metaPosterCompact,
              ]}
            />
          )}
          <WatchStatusThumbnailOverlay
            state={showProgress}
            accent={accent}
            showCountOnWatched
          />
        </View>
        <View style={{ flex: 1, gap: 10, minWidth: 0 }}>
          <Text
            style={[styles.metaTitle, layout.isCompact && { fontSize: 22 }]}
          >
            {showTitle}
          </Text>
          <Text style={styles.metaLine}>
            {episodes.length} episode{episodes.length === 1 ? '' : 's'} across{' '}
            {seasons.length} season{seasons.length === 1 ? '' : 's'}
            {vote ? ` · ★ ${vote}` : ''}
          </Text>
          {showOverview ? (
            <Text
              numberOfLines={layout.isCompact ? 4 : 6}
              style={styles.overview}
            >
              {showOverview}
            </Text>
          ) : null}
          {showProgress.kind === 'inProgress' || showProgress.kind === 'watched' ? (
            <View
              style={[
                styles.showProgressTrack,
                layout.isCompact && { maxWidth: '100%' },
              ]}
            >
              <View
                style={[
                  styles.showProgressFill,
                  {
                    width: `${Math.min(1, showProgress.progress || (showProgress.completedCount ?? 0) / Math.max(1, showProgress.totalCount ?? 1)) * 100}%`,
                    backgroundColor: accent,
                  },
                ]}
              />
            </View>
          ) : null}
          <View style={styles.playRow}>
            <Pressable
              style={[
                styles.playBtn,
                { backgroundColor: accent },
                layout.isCompact && styles.playBtnCompact,
              ]}
              disabled={!firstPlayable}
              onPress={() => firstPlayable && playEpisode(firstPlayable, 'auto')}
            >
              <Text style={styles.playBtnDark}>Play</Text>
            </Pressable>
            <Pressable
              style={[
                styles.playBtn,
                styles.playBtnOutline,
                layout.isCompact && styles.playBtnCompact,
              ]}
              disabled={!firstPlayable}
              onPress={() => firstPlayable && playEpisode(firstPlayable, 'direct')}
            >
              <Text style={styles.playBtnLight}>Play raw file</Text>
            </Pressable>
            <Pressable
              style={[
                styles.playBtn,
                styles.playBtnOutline,
                layout.isCompact && styles.playBtnCompact,
              ]}
              disabled={!firstPlayable}
              onPress={() => firstPlayable && playEpisode(firstPlayable, 'remux')}
            >
              <Text style={styles.playBtnLight}>Play via server stream</Text>
            </Pressable>
            <Pressable
              style={[
                styles.playBtn,
                styles.playBtnOutline,
                layout.isCompact && styles.playBtnCompact,
              ]}
              disabled={!firstPlayable}
              onPress={() => firstPlayable && playEpisode(firstPlayable, 'cast')}
            >
              <Text style={styles.playBtnLight}>Play on TV</Text>
            </Pressable>
          </View>
          {error ? <Text style={styles.error}>{error}</Text> : null}
          {statusMsg ? <Text style={styles.ok}>{statusMsg}</Text> : null}
        </View>
      </View>

      <Text style={[styles.section, { paddingHorizontal: detailPad }]}>
        Seasons
      </Text>
      <View style={{ paddingHorizontal: detailPad, width: '100%' }}>
      <TvHubSeasonTabs
        seasons={seasons}
        selected={selectedSeason ?? seasons[0] ?? 1}
        accent={accent}
        posterForSeason={(sk) => seasonPosterUriForSeason(episodes, sk)}
        onSelect={onSeasonSelect}
        onPlaySeason={(sk) => {
          const ep = episodes.find((e) => tvSeasonSortKeyFromItem(e) === sk);
          if (ep) playEpisode(ep, 'auto');
        }}
        progressForSeason={(sk) => {
          const eps = episodes.filter((e) => tvSeasonSortKeyFromItem(e) === sk);
          const st = progressIndex.displayForSeason(eps, rootId);
          if (!eps.length) return null;
          return {
            watched: st.completedCount ?? 0,
            total: eps.length,
          };
        }}
        overflowForSeason={(sk) => {
          const eps = episodes.filter(
            (ep) => tvSeasonSortKeyFromItem(ep) === sk
          );
          return [
            {
              id: 'played',
              label: 'Mark season played',
              onPress: () => void markItems(eps, 'played'),
            },
            {
              id: 'unplayed',
              label: 'Mark season unplayed',
              onPress: () => void markItems(eps, 'unplayed'),
            },
          ];
        }}
      />
      </View>

      {seasonOverview ? (
        <Text
          style={[styles.seasonOverview, { paddingHorizontal: detailPad }]}
          numberOfLines={5}
        >
          {seasonOverview}
        </Text>
      ) : null}

      <Text style={[styles.section, { paddingHorizontal: detailPad }]}>
        Episodes
      </Text>
      <View style={{ paddingHorizontal: detailPad, width: '100%' }}>
      {contentEpisodes.length === 0 ? (
        <Text style={styles.metaLine}>No episodes in this season.</Text>
      ) : (
        <View style={[styles.epGrid, { gap: epGap }]}>
        {contentEpisodes.map((ep, i) => {
          const path = rowPath(ep);
          const r = rowRoot(ep) || rootId;
          const epWatch = progressIndex.displayForEpisode(ep, r);
          return (
            <TvHubEpisodeTile
              key={path || `${contentSeason}-${i}`}
              episode={{
                ...ep,
                watched: epWatch.kind === 'watched',
                played: epWatch.kind === 'watched',
              }}
              seriesPoster={seriesSample}
              accent={accent}
              cascadeIndex={i}
              staggerMs={stagger}
              phase={phase}
              cardWidth={cardWidth}
              imageGeneration={contentSeason ?? 0}
              onPlay={() => playEpisode(ep, 'auto')}
              onOpenDetails={() =>
                router.push({
                  pathname: '/item/[path]',
                  params: { path, root: String(r), silo: 'tv' },
                })
              }
              overflowActions={[
                {
                  id: 'play',
                  label: 'Play',
                  onPress: () => playEpisode(ep, 'auto'),
                },
                {
                  id: 'direct',
                  label: 'Play raw file',
                  onPress: () => playEpisode(ep, 'direct'),
                },
                {
                  id: 'stream',
                  label: 'Play via server stream',
                  onPress: () => playEpisode(ep, 'remux'),
                },
                {
                  id: 'details',
                  label: 'Details',
                  onPress: () =>
                    router.push({
                      pathname: '/item/[path]',
                      params: { path, root: String(r), silo: 'tv' },
                    }),
                },
                {
                  id: 'played',
                  label: 'Mark played',
                  onPress: () => void markItems([ep], 'played'),
                },
                {
                  id: 'unplayed',
                  label: 'Mark unplayed',
                  onPress: () => void markItems([ep], 'unplayed'),
                },
              ]}
            />
          );
        })}
        </View>
      )}
      </View>
    </ScrollView>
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
  },
  page: { paddingBottom: 120, backgroundColor: '#0A0C12' },
  heroWrap: { marginBottom: 8, position: 'relative', width: '100%' },
  backdrop: { ...StyleSheet.absoluteFill, width: '100%', height: '100%' },
  heroVignette: { ...StyleSheet.absoluteFill },
  heroContent: {
    flex: 1,
    justifyContent: 'flex-end',
    padding: spacing.detailHeroH,
    paddingBottom: 28,
  },
  logo: { width: 320, height: 96, maxWidth: '70%' },
  title: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_700Bold',
    fontSize: 32,
  },
  heroActions: { position: 'absolute', top: 12, right: 12 },
  metaStrip: {
    flexDirection: 'row',
    gap: 20,
    marginBottom: 28,
    marginTop: 8,
    width: '100%',
  },
  metaPosterWrap: {
    width: 180,
    height: 270,
    position: 'relative',
    backgroundColor: colors.surface3,
    alignSelf: 'flex-start',
  },
  metaPoster: {
    width: 180,
    height: 270,
    backgroundColor: colors.surface3,
  },
  metaPosterCompact: {
    width: 120,
    height: 180,
  },
  emptyBox: {},
  metaTitle: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_700Bold',
    fontSize: 26,
  },
  metaLine: {
    color: colors.onSurfaceVariant,
    fontSize: 14,
    fontFamily: 'Exo2_400Regular',
  },
  overview: {
    color: colors.onSurfaceVariant,
    fontSize: 14,
    lineHeight: 21,
  },
  showProgressTrack: {
    height: 4,
    backgroundColor: 'rgba(255,255,255,0.15)',
    borderRadius: 2,
    overflow: 'hidden',
    maxWidth: 280,
  },
  showProgressFill: { height: '100%' },
  playRow: { flexDirection: 'row', flexWrap: 'wrap', gap: 8, marginTop: 4 },
  playBtn: {
    minHeight: 44,
    paddingHorizontal: 14,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
  },
  playBtnCompact: {
    flexGrow: 1,
    minWidth: '46%',
  },
  playBtnOutline: {
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.35)',
  },
  playBtnDark: { color: '#0A0C12', fontFamily: 'Exo2_600SemiBold', fontSize: 13 },
  playBtnLight: { color: '#E8EAED', fontFamily: 'Exo2_600SemiBold', fontSize: 13 },
  section: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_700Bold',
    fontSize: 22,
    marginBottom: 14,
  },
  seasonOverview: {
    color: colors.onSurfaceVariant,
    fontSize: 13,
    lineHeight: 18,
    marginBottom: 16,
  },
  epGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    width: '100%',
    alignContent: 'flex-start',
  },
  error: { color: '#E86B8A' },
  ok: { color: '#7DCEA0' },
});
