import React, { useEffect, useMemo, useState } from 'react';
import {
  ActivityIndicator,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { getHomeCinemaClient } from '../../src/api/homeCinemaClient';
import {
  resolveBackdropUri,
  resolveLogoUri,
  resolvePosterUri,
} from '../../src/catalog/catalogImages';
import { theaterDetailFieldsFromMeta } from '../../src/catalog/theaterDetailFields';
import { inferTvShowFolderTitleFromRelPath } from '../../src/catalog/continueWatching';
import { LibraryUiScheduler } from '../../src/catalog/libraryUiScheduler';
import { musicPlaybackController } from '../../src/playback/musicPlaybackController';
import { AppChrome } from '../../src/components/AppChrome';
import { BreadcrumbTrail } from '../../src/components/BreadcrumbTrail';
import {
  ItemOverflowMenu,
  type OverflowAction,
} from '../../src/components/menus/ItemOverflowMenu';
import { colors, spacing, SECTION_LABELS, SECTION_ACCENTS, type LibrarySection } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';
import { HomeCinemaLoader } from '../../src/ui/loading/HomeCinemaLoader';
import { useResponsiveLayout } from '../../src/layout/useResponsiveLayout';

type MetaCandidate = {
  title?: string;
  year?: number | string | null;
  overview?: string;
  posterUrl?: string | null;
  tmdbId?: number | string;
  tvdbId?: number | string;
  imvdbVideoId?: string;
  recordingMbid?: string;
  releaseMbid?: string;
  artistMbid?: string;
  kind?: string;
  raw: Record<string, unknown>;
};

function normalizeCandidates(payload: Record<string, unknown>): MetaCandidate[] {
  const list =
    (Array.isArray(payload.candidates) && payload.candidates) ||
    (Array.isArray(payload.items) && payload.items) ||
    [];
  return (list as Record<string, unknown>[]).map((c) => ({
    title: typeof c.title === 'string' ? c.title : undefined,
    year: (c.year as number | string | null | undefined) ?? null,
    overview: typeof c.overview === 'string' ? c.overview : undefined,
    posterUrl: typeof c.posterUrl === 'string' ? c.posterUrl : null,
    tmdbId: c.tmdbId as number | string | undefined,
    tvdbId: c.tvdbId as number | string | undefined,
    imvdbVideoId:
      typeof c.imvdbVideoId === 'string' ? c.imvdbVideoId : undefined,
    recordingMbid:
      typeof c.recordingMbid === 'string' ? c.recordingMbid : undefined,
    releaseMbid:
      typeof c.releaseMbid === 'string' ? c.releaseMbid : undefined,
    artistMbid: typeof c.artistMbid === 'string' ? c.artistMbid : undefined,
    kind: typeof c.kind === 'string' ? c.kind : undefined,
    raw: c,
  }));
}

function pickBodyFromCandidate(c: MetaCandidate): Record<string, unknown> {
  const pick: Record<string, unknown> = {};
  for (const k of [
    'tmdbId',
    'tvdbId',
    'imvdbVideoId',
    'recordingMbid',
    'releaseMbid',
    'artistMbid',
    'kind',
    'source',
  ]) {
    if (c.raw[k] != null) pick[k] = c.raw[k];
  }
  return pick;
}

function siloFromCategory(cat: string | null | undefined): string | undefined {
  if (!cat) return undefined;
  const c = cat.toLowerCase();
  if (c === 'movie' || c === 'movies') return 'movie';
  if (c === 'tv') return 'tv';
  if (c === 'music_video' || c === 'musicvideo') return 'music_video';
  if (c === 'music') return 'music';
  return undefined;
}

type CastRow = { name: string; character?: string };

function parseTopCast(raw: unknown): CastRow[] {
  if (!Array.isArray(raw)) return [];
  const out: CastRow[] = [];
  for (const e of raw) {
    if (!e || typeof e !== 'object') continue;
    const m = e as Record<string, unknown>;
    const name = typeof m.name === 'string' ? m.name : null;
    if (!name) continue;
    out.push({
      name,
      character: typeof m.character === 'string' ? m.character : undefined,
    });
    if (out.length >= 12) break;
  }
  return out;
}

/** Flutter CatalogDetailScreen — logos, backdrop, ratings, cast, rematch. */
export default function ItemDetailScreen() {
  const { path, root, silo } = useLocalSearchParams<{
    path: string;
    root?: string;
    silo?: string;
  }>();
  const rootId = Number(root ?? 0) || 0;
  const decoded = decodeURIComponent(String(path ?? ''));
  const metadataSilo =
    typeof silo === 'string' && silo.trim() ? silo.trim() : undefined;
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const layout = useResponsiveLayout();
  const [loading, setLoading] = useState(true);
  const [meta, setMeta] = useState<Record<string, unknown>>({});
  const [seasonPosters, setSeasonPosters] = useState<
    { season: number; uri: string | null }[]
  >([]);
  const [durationSec, setDurationSec] = useState<number | null>(null);
  const [rematchOpen, setRematchOpen] = useState(false);
  const [rematchBusy, setRematchBusy] = useState(false);
  const [rematchError, setRematchError] = useState<string | null>(null);
  const [candidates, setCandidates] = useState<MetaCandidate[]>([]);
  const [query, setQuery] = useState('');
  const [applyBusy, setApplyBusy] = useState(false);
  const [applyMsg, setApplyMsg] = useState<string | null>(null);

  const isMusic =
    metadataSilo === 'music' ||
    String(meta.category ?? '').toLowerCase() === 'music';

  const goPlay = (mode?: 'auto' | 'direct' | 'remux') => {
    if (isMusic) {
      void musicPlaybackController.playRows(
        [{ ...meta, path: decoded, root: rootId }],
        0
      );
      router.push('/music/now-playing');
      return;
    }
    router.push({
      pathname: '/player/[path]',
      params: {
        path: decoded,
        root: String(rootId),
        ...(mode && mode !== 'auto' ? { mode } : {}),
      },
    });
  };

  const markPlayed = async (kind: 'played' | 'unplayed') => {
    try {
      const client = getHomeCinemaClient();
      if (kind === 'played') {
        await client.libraryPlaybackProgressMarkPlayed([
          { root: rootId, path: decoded },
        ]);
      } else {
        await client.libraryPlaybackProgressMarkUnplayed([
          { root: rootId, path: decoded },
        ]);
      }
    } catch {
      /* ignore */
    }
  };

  const reloadBundle = async () => {
    const client = getHomeCinemaClient();
    const bundle = await client.libraryItemDetailBundle({
      root: rootId,
      path: decoded,
    });
    const item =
      (bundle.meta as Record<string, unknown> | undefined) ||
      (bundle.item as Record<string, unknown> | undefined) ||
      bundle;
    setMeta(item);
    if (typeof bundle.durationSec === 'number') {
      setDurationSec(bundle.durationSec);
    }
    const sp = Array.isArray(bundle.seasonPosters)
      ? (bundle.seasonPosters as Record<string, unknown>[])
      : [];
    setSeasonPosters(
      sp.map((row) => {
        const season =
          typeof row.season === 'number'
            ? row.season
            : Number(row.season) || 0;
        const uri =
          (typeof row.posterLocalKey === 'string' &&
            client.posterUrl(row.posterLocalKey)) ||
          (typeof row.posterUrl === 'string' ? row.posterUrl : null);
        return { season, uri };
      })
    );
  };

  useEffect(() => {
    const cancel = LibraryUiScheduler.afterSelectionTransition(() => {
      void (async () => {
        try {
          await reloadBundle();
        } catch (e) {
          setMeta({
            overview: e instanceof Error ? e.message : String(e),
          });
        } finally {
          setLoading(false);
        }
      })();
    });
    return () => cancel();
  }, [decoded, rootId]); // eslint-disable-line react-hooks/exhaustive-deps

  const fields = theaterDetailFieldsFromMeta(meta, decoded);
  const title = fields.title;
  const overview = fields.overview;
  const seriesOverview = fields.seriesOverview;
  const poster = fields.stillOrPosterUri || resolvePosterUri(meta);
  const logo = resolveLogoUri(meta);
  const backdrop = resolveBackdropUri(meta);
  const cast = useMemo(() => parseTopCast(meta.topCast), [meta.topCast]);
  const year = fields.year;
  const rating =
    typeof meta.voteAverage === 'number' ? meta.voteAverage.toFixed(1) : null;
  const voteCount =
    typeof meta.voteCount === 'number' ? meta.voteCount : null;
  const contentRating =
    typeof meta.contentRating === 'string' ? meta.contentRating : null;
  const tagline = typeof meta.tagline === 'string' ? meta.tagline : null;
  const showTitle = fields.showEyebrow;
  const seasonEpisodeLine = fields.seasonEpisodeLine;
  const genres = useMemo(() => {
    const g = meta.genres;
    if (!Array.isArray(g)) return [] as string[];
    return g
      .map((x) =>
        typeof x === 'string'
          ? x
          : String((x as { name?: string })?.name ?? '')
      )
      .filter(Boolean)
      .slice(0, 8);
  }, [meta.genres]);
  const endsAt =
    durationSec != null && durationSec > 0
      ? new Date(Date.now() + durationSec * 1000).toLocaleTimeString([], {
          hour: 'numeric',
          minute: '2-digit',
        })
      : null;

  const loadCandidates = async (q?: string) => {
    setRematchBusy(true);
    setRematchError(null);
    try {
      const c = await getHomeCinemaClient().libraryMetadataCandidates({
        root: rootId,
        path: decoded,
        q: q && q.trim().length >= 2 ? q.trim() : undefined,
        metadataSilo:
          metadataSilo ??
          siloFromCategory(
            typeof meta.category === 'string' ? meta.category : undefined
          ),
      });
      setCandidates(normalizeCandidates(c));
    } catch (e) {
      setRematchError(e instanceof Error ? e.message : String(e));
      setCandidates([]);
    } finally {
      setRematchBusy(false);
    }
  };

  const applyPick = async (cand: MetaCandidate) => {
    setApplyBusy(true);
    setApplyMsg(null);
    try {
      await getHomeCinemaClient().libraryMetadataApply({
        root: rootId,
        paths: [decoded],
        pick: pickBodyFromCandidate(cand),
      });
      setApplyMsg('Metadata applied');
      await reloadBundle();
    } catch (e) {
      setRematchError(e instanceof Error ? e.message : String(e));
    } finally {
      setApplyBusy(false);
    }
  };

  const overflowActions = useMemo((): OverflowAction[] => {
    const actions: OverflowAction[] = [
      { id: 'play', label: 'Play', onPress: () => goPlay('auto') },
    ];
    if (!isMusic) {
      actions.push(
        {
          id: 'direct',
          label: 'Play raw file',
          onPress: () => goPlay('direct'),
        },
        {
          id: 'stream',
          label: 'Play via server stream',
          onPress: () => goPlay('remux'),
        },
        {
          id: 'cast',
          label: 'Play on TV',
          onPress: () =>
            router.push({
              pathname: '/cast',
              params: {
                path: decoded,
                root: String(rootId),
                title,
              },
            }),
        }
      );
    }
    actions.push(
      {
        id: 'rematch',
        label: 'Re-fetch metadata',
        onPress: () => {
          setRematchOpen(true);
          LibraryUiScheduler.afterPaintThenIdle(() => {
            void loadCandidates();
          });
        },
      },
      {
        id: 'played',
        label: 'Mark played',
        onPress: () => void markPlayed('played'),
      },
      {
        id: 'unplayed',
        label: 'Mark unplayed',
        onPress: () => void markPlayed('unplayed'),
      }
    );
    return actions;
  }, [isMusic, decoded, rootId, title]); // eslint-disable-line react-hooks/exhaustive-deps

  // Must run before any early return — Rules of Hooks.
  const folderTitle = useMemo(
    () => inferTvShowFolderTitleFromRelPath(decoded),
    [decoded]
  );

  if (loading) {
    return (
      <View style={styles.fill}>
        <AppChrome title="Details" accent={accent} />
        <View style={styles.center}>
          <HomeCinemaLoader accent={accent} />
        </View>
      </View>
    );
  }

  const cat =
    (typeof meta.category === 'string' && meta.category.toLowerCase()) ||
    (metadataSilo ?? '').toLowerCase();
  const sectionKey: LibrarySection =
    isMusic || cat === 'music'
      ? 'music'
      : cat === 'music_video' ||
          cat === 'musicvideo' ||
          metadataSilo === 'music_video'
        ? 'musicVideo'
        : fields.isTv || cat === 'tv' || metadataSilo === 'tv'
          ? 'tv'
          : 'movies';
  const chromeTitle = SECTION_LABELS[sectionKey];
  const chromeHref =
    sectionKey === 'music'
      ? '/music'
      : sectionKey === 'musicVideo'
        ? '/videos'
        : sectionKey === 'tv'
          ? '/tv'
          : '/movies';
  const chromeAccent = SECTION_ACCENTS[sectionKey] || accent;

  const crumbs = fields.isTv
    ? [
        {
          label: 'TV',
          onPress: () => router.push('/tv' as never),
        },
        ...(showTitle || folderTitle
          ? [
              {
                label: showTitle || folderTitle!,
                onPress: () =>
                  router.push({
                    pathname: '/tv/show',
                    params: {
                      title: showTitle || folderTitle || '',
                      root: String(rootId),
                      ...(folderTitle ? { folderTitle } : null),
                    },
                  }),
              },
            ]
          : []),
        { label: seasonEpisodeLine || title },
      ]
    : [
        {
          label: chromeTitle,
          onPress: () => router.push(chromeHref as never),
        },
        { label: title },
      ];

  return (
    <View style={styles.fill}>
      <AppChrome title={chromeTitle} accent={chromeAccent} />
      <BreadcrumbTrail crumbs={crumbs} accent={chromeAccent} />
      <View style={styles.fill}>
      {backdrop ? (
        <Image
          source={{ uri: backdrop }}
          style={styles.backdropFull}
          contentFit="cover"
          blurRadius={24}
        />
      ) : null}
      <View style={styles.backdropScrim} />
      <ScrollView
        contentContainerStyle={[
          styles.page,
          { padding: layout.detailPad, paddingBottom: spacing.pageBottom + 80 },
        ]}
      >
      <View
        style={[
          styles.heroRow,
          layout.isCompact && { flexDirection: 'column', alignItems: 'center' },
        ]}
      >
        {poster ? (
          <Image
            source={{ uri: poster }}
            style={[
              styles.poster,
              layout.isCompact && { width: 140, height: 210 },
            ]}
            contentFit="cover"
          />
        ) : (
          <View
            style={[
              styles.poster,
              styles.posterEmpty,
              layout.isCompact && { width: 140, height: 210 },
            ]}
          />
        )}
        <View style={{ flex: 1, gap: 8, minWidth: 0, width: '100%' }}>
          {logo ? (
            <Image
              source={{ uri: logo }}
              style={styles.logo}
              contentFit="contain"
            />
          ) : null}
          <View style={styles.titleRow}>
            <Text
              style={[
                styles.title,
                layout.isCompact && { fontSize: 22, flex: 1 },
              ]}
            >
              {title.toUpperCase()}
            </Text>
            <ItemOverflowMenu actions={overflowActions} accent={accent} />
          </View>
          <Text style={styles.metaLine}>
            {[
              showTitle,
              seasonEpisodeLine,
              year,
              durationSec != null
                ? `${Math.floor(durationSec / 3600) > 0 ? `${Math.floor(durationSec / 3600)}h ` : ''}${Math.round((durationSec % 3600) / 60)}m`
                : null,
              endsAt ? `Ends at ${endsAt}` : null,
            ]
              .filter(Boolean)
              .join(' · ')}
          </Text>
          <View style={styles.chipRow}>
            {contentRating ? (
              <View style={styles.ratingBox}>
                <Text style={styles.ratingBoxText}>{contentRating}</Text>
              </View>
            ) : null}
            {rating ? (
              <Text style={styles.metaLine}>
                {rating} / 10
                {voteCount != null
                  ? ` · ${(voteCount / 1000).toFixed(1)}k votes`
                  : ''}
              </Text>
            ) : null}
          </View>
          <View style={styles.chipRow}>
            {genres.map((g) => (
              <View key={g} style={[styles.genreChip, { borderColor: accent + '88' }]}>
                <Text style={[styles.genreText, { color: accent }]}>{g}</Text>
              </View>
            ))}
          </View>
          {tagline ? <Text style={styles.tagline}>{tagline}</Text> : null}
        </View>
      </View>

      {/* Playback actions first — before blurb / path / seasons so play is always above the fold. */}
      <View
        style={[
          styles.row,
          layout.isCompact && styles.rowCompact,
          { marginTop: 4 },
        ]}
      >
        <Pressable
          style={[
            styles.btn,
            { backgroundColor: accent },
            layout.isCompact && styles.btnCompact,
          ]}
          onPress={() => goPlay('auto')}
        >
          <Text style={styles.btnTextDark}>
            {isMusic ? 'Play' : 'Play (server stream)'}
          </Text>
        </Pressable>
        {!isMusic ? (
          <Pressable
            style={[
              styles.btn,
              { borderColor: accent, borderWidth: 1 },
              layout.isCompact && styles.btnCompact,
            ]}
            onPress={() =>
              router.push({
                pathname: '/cast',
                params: { path: decoded, root: String(rootId), title },
              })
            }
          >
            <Text style={styles.btnText}>Play on TV</Text>
          </Pressable>
        ) : null}
        <Pressable
          style={[
            styles.btn,
            { borderColor: colors.border, borderWidth: 1 },
            layout.isCompact && styles.btnCompact,
          ]}
          onPress={() => {
            setRematchOpen(true);
            LibraryUiScheduler.afterPaintThenIdle(() => {
              void loadCandidates();
            });
          }}
        >
          <Text style={styles.btnText}>Re-fetch metadata</Text>
        </Pressable>
      </View>

      {overview ? <Text style={styles.overview}>{overview}</Text> : null}
      {seriesOverview ? (
        <View style={{ gap: 6, marginTop: 12 }}>
          <Text style={styles.section}>Series overview</Text>
          <Text style={styles.overview}>{seriesOverview}</Text>
        </View>
      ) : null}

      <Text style={styles.pathLine} numberOfLines={2}>
        {decoded}
      </Text>

      {seasonPosters.length > 0 ? (
        <View style={styles.seasonRow}>
          <Text style={styles.section}>Seasons</Text>
          <ScrollView horizontal showsHorizontalScrollIndicator={false}>
            {seasonPosters.map((s) => (
              <View key={s.season} style={styles.seasonCard}>
                {s.uri ? (
                  <Image
                    source={{ uri: s.uri }}
                    style={styles.seasonPoster}
                    contentFit="cover"
                  />
                ) : (
                  <View style={[styles.seasonPoster, styles.posterEmpty]} />
                )}
                <Text style={styles.seasonLabel}>
                  {s.season === 0 ? 'Specials' : `Season ${s.season}`}
                </Text>
              </View>
            ))}
          </ScrollView>
        </View>
      ) : null}

      {cast.length > 0 ? (
        <View style={{ marginBottom: 16 }}>
          <Text style={styles.section}>Cast</Text>
          <ScrollView horizontal showsHorizontalScrollIndicator={false}>
            {cast.map((c) => (
              <View key={c.name} style={styles.castCard}>
                <View style={styles.castAvatar}>
                  <Text style={styles.castInitial}>{c.name.slice(0, 1)}</Text>
                </View>
                <Text style={styles.castName} numberOfLines={1}>
                  {c.name}
                </Text>
                {c.character ? (
                  <Text style={styles.castRole} numberOfLines={1}>
                    ({c.character})
                  </Text>
                ) : null}
              </View>
            ))}
          </ScrollView>
        </View>
      ) : null}

      {rematchOpen ? (
        <View style={styles.rematch}>
          <Text style={styles.section}>Metadata rematch</Text>
          <View style={styles.searchRow}>
            <TextInput
              value={query}
              onChangeText={setQuery}
              placeholder="Search title…"
              placeholderTextColor={colors.onSurfaceVariant}
              style={styles.input}
              onSubmitEditing={() => void loadCandidates(query)}
            />
            <Pressable
              style={[styles.btn, { backgroundColor: accent }]}
              onPress={() => void loadCandidates(query)}
            >
              <Text style={styles.btnTextDark}>Search</Text>
            </Pressable>
          </View>
          {rematchBusy ? (
            <ActivityIndicator color={accent} style={{ marginVertical: 12 }} />
          ) : null}
          {rematchError ? (
            <Text style={styles.error}>{rematchError}</Text>
          ) : null}
          {applyMsg ? <Text style={styles.ok}>{applyMsg}</Text> : null}
          {candidates.map((c, i) => (
            <Pressable
              key={`${c.title}-${i}`}
              style={styles.cand}
              disabled={applyBusy}
              onPress={() => void applyPick(c)}
            >
              {c.posterUrl ? (
                <Image
                  source={{ uri: c.posterUrl }}
                  style={styles.candPoster}
                  contentFit="cover"
                />
              ) : (
                <View style={[styles.candPoster, styles.posterEmpty]} />
              )}
              <View style={{ flex: 1 }}>
                <Text style={styles.candTitle}>
                  {c.title ?? 'Untitled'}
                  {c.year != null ? ` (${c.year})` : ''}
                </Text>
                {c.overview ? (
                  <Text numberOfLines={2} style={styles.candOverview}>
                    {c.overview}
                  </Text>
                ) : null}
              </View>
            </Pressable>
          ))}
        </View>
      ) : null}
    </ScrollView>
    </View>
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
  backdropFull: {
    ...StyleSheet.absoluteFill,
    opacity: 0.45,
  },
  backdropScrim: {
    ...StyleSheet.absoluteFill,
    backgroundColor: 'rgba(10,12,18,0.72)',
  },
  page: {
    paddingBottom: spacing.pageBottom + 80,
  },
  heroRow: { flexDirection: 'row', gap: 16, marginBottom: 16, width: '100%' },
  poster: {
    width: 160,
    height: 240,
    borderRadius: 0,
    backgroundColor: colors.surface3,
  },
  posterEmpty: {},
  logo: { width: '100%', height: 56 },
  titleRow: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    gap: 8,
    width: '100%',
  },
  title: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_700Bold',
    fontSize: 26,
    letterSpacing: 0.5,
    flexShrink: 1,
  },
  metaLine: {
    color: colors.onSurfaceVariant,
    fontSize: 13,
    fontFamily: 'Exo2_400Regular',
  },
  chipRow: { flexDirection: 'row', flexWrap: 'wrap', gap: 8, alignItems: 'center' },
  ratingBox: {
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.45)',
    paddingHorizontal: 8,
    paddingVertical: 3,
  },
  ratingBoxText: {
    color: '#fff',
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 12,
  },
  genreChip: {
    borderWidth: 1,
    borderRadius: 999,
    paddingHorizontal: 10,
    paddingVertical: 4,
  },
  genreText: { fontFamily: 'Exo2_600SemiBold', fontSize: 12 },
  tagline: {
    color: colors.onSurfaceVariant,
    fontStyle: 'italic',
    fontSize: 14,
  },
  overview: {
    color: colors.onSurface,
    fontFamily: 'Exo2_400Regular',
    lineHeight: 22,
    marginBottom: 12,
  },
  pathLine: {
    color: colors.onSurfaceVariant,
    fontSize: 11,
    marginBottom: 14,
    fontFamily: 'Exo2_400Regular',
  },
  section: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_600SemiBold',
    fontSize: 16,
    marginBottom: 8,
  },
  seasonRow: { marginBottom: 16 },
  seasonCard: { width: 90, marginRight: 10 },
  seasonPoster: {
    width: 90,
    height: 135,
    backgroundColor: colors.surface3,
  },
  seasonLabel: {
    color: colors.onSurfaceVariant,
    fontSize: 11,
    marginTop: 4,
    textAlign: 'center',
  },
  castCard: { width: 88, marginRight: 12, alignItems: 'center' },
  castAvatar: {
    width: 64,
    height: 64,
    borderRadius: 32,
    backgroundColor: colors.surface3,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 6,
  },
  castInitial: {
    color: '#fff',
    fontSize: 20,
    fontFamily: 'Oxanium_600SemiBold',
  },
  castName: {
    color: '#fff',
    fontSize: 11,
    textAlign: 'center',
    fontFamily: 'Exo2_600SemiBold',
  },
  castRole: { color: '#8B93A5', fontSize: 10, textAlign: 'center' },
  row: { flexDirection: 'row', flexWrap: 'wrap', gap: 10, marginBottom: 20 },
  rowCompact: { flexDirection: 'column', flexWrap: 'nowrap', width: '100%' },
  btn: {
    minHeight: 44,
    paddingHorizontal: 16,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
  },
  btnCompact: { width: '100%', alignSelf: 'stretch' },
  btnText: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
  },
  btnTextDark: {
    color: '#0A0C12',
    fontFamily: 'Exo2_600SemiBold',
  },
  rematch: {
    marginTop: 8,
    paddingTop: 16,
    borderTopWidth: StyleSheet.hairlineWidth,
    borderTopColor: colors.border,
  },
  searchRow: { flexDirection: 'row', gap: 8, marginBottom: 12 },
  input: {
    flex: 1,
    minHeight: 44,
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: 8,
    paddingHorizontal: 12,
    color: colors.onSurface,
    backgroundColor: 'rgba(10,12,18,0.55)',
  },
  cand: {
    flexDirection: 'row',
    gap: 12,
    paddingVertical: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
    borderBottomColor: colors.border,
  },
  candPoster: {
    width: 48,
    height: 72,
    backgroundColor: colors.surface3,
  },
  candTitle: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 14,
  },
  candOverview: {
    color: colors.onSurfaceVariant,
    fontSize: 12,
    marginTop: 4,
  },
  error: { color: '#E86B8A', marginBottom: 8 },
  ok: { color: '#7DCEA0', marginBottom: 8 },
});
