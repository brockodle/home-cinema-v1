import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  FlatList,
  Pressable,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { LinearGradient } from 'expo-linear-gradient';
import { getHomeCinemaClient } from '../api/homeCinemaClient';
import { BrowseGridMetrics } from '../catalog/browseGridMetrics';
import {
  libraryBrowseApiMismatchMessage,
  libraryBrowseResponseLooksValid,
  moviePrimaryPath,
  parseLibraryBrowseRows,
  rowPosterLocalKey,
  rowPosterUrl,
  rowSubtitle,
  rowTitle,
  type CatalogRow,
} from '../catalog/browseCommon';
import {
  hubEpisodesFromRow,
  PlaybackProgressIndex,
} from '../catalog/playbackWatchStatus';
import { LibraryUserPriorityGate } from '../catalog/libraryUserPriorityGate';
import { LibraryUiScheduler } from '../catalog/libraryUiScheduler';
import { SelectionContentGate } from '../catalog/selectionContentGate';
import { colors } from '../theme/tokens';
import { useLibraryTheme } from '../theme/ThemeProvider';
import { cachePosterUri } from '../storage/posterCache';
import { MaskedContentHost } from '../ui/loading/MaskedContentHost';
import { HomeCinemaLoader } from '../ui/loading/HomeCinemaLoader';
import { WatchStatusThumbnailOverlay } from './WatchStatusThumbnailOverlay';
import { CascadeReveal } from './CascadeReveal';

const LETTERS = ['All', ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''), '#'];

type Props = {
  category: 'movie' | 'tv';
  pageSize?: number;
  onOpenRow: (row: CatalogRow) => void;
};

/**
 * Movies / TV server browse (`GET /api/library/browse`) — Flutter
 * LibraryMoviesBrowseController / LibraryTvBrowseController.
 */
export function LibraryBrowseGrid({
  category,
  pageSize = 48,
  onOpenRow,
}: Props) {
  const { accent } = useLibraryTheme();
  const { width } = useWindowDimensions();
  const numColumns = BrowseGridMetrics.columnCount(width);
  const cross = BrowseGridMetrics.responsiveCrossExtent(width);
  const scale = BrowseGridMetrics.layoutScale(cross, width);
  const compact = width < BrowseGridMetrics.compactBreakpoint;
  const gutter = compact ? 10 : BrowseGridMetrics.gutter(scale);
  const gridPad = compact ? 12 : BrowseGridMetrics.gridPad(scale);
  const captionPad = BrowseGridMetrics.captionPad(scale);
  const titleSize = BrowseGridMetrics.titleSize(scale);
  // Tall 2:3 portrait relative to *cell* width (not fitted cross) — using
  // `cross` while laying out at `cellWidth` made boxes too wide and over-cropped.
  const cellWidth =
    (width - gridPad * 2 - gutter * (numColumns - 1)) / numColumns;
  const posterH = Math.round(cellWidth * 1.5);

  const [letter, setLetter] = useState<string | null>(null);
  const [offset, setOffset] = useState(0);
  const [rows, setRows] = useState<CatalogRow[]>([]);
  const [total, setTotal] = useState(0);
  const [hasMore, setHasMore] = useState(false);
  const [loading, setLoading] = useState(true);
  const [masking, setMasking] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [selectedKey, setSelectedKey] = useState<string | null>(null);
  const [progressIndex, setProgressIndex] = useState(
    () => PlaybackProgressIndex.fromEntries([])
  );
  const [gate] = useState(() => new SelectionContentGate<string | null>(null));
  const fetchedOnce = useRef(false);
  const gen = useRef(0);

  useEffect(() => {
    const unsub = gate.subscribe(() => setSelectedKey(gate.selected));
    return () => {
      unsub();
      gate.dispose();
    };
  }, [gate]);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      try {
        const j = await getHomeCinemaClient().libraryPlaybackProgressList(0, {
          limit: 48,
        });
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
    return () => {
      cancelled = true;
    };
  }, [category]);

  const load = useCallback(
    async (opts: {
      nextOffset: number;
      nextLetter: string | null;
      mask: boolean;
    }) => {
      const g = ++gen.current;
      LibraryUserPriorityGate.bumpInteraction();
      const showFull = !fetchedOnce.current && rows.length === 0;
      if (opts.mask && !showFull) setMasking(true);
      else if (showFull) setLoading(true);
      try {
        const raw = await getHomeCinemaClient().libraryBrowse({
          category,
          offset: opts.nextOffset,
          limit: pageSize,
          letter: opts.nextLetter,
          slim: true,
        });
        if (g !== gen.current) return;
        if (!libraryBrowseResponseLooksValid(raw)) {
          throw new Error(libraryBrowseApiMismatchMessage(raw));
        }
        const parsed = parseLibraryBrowseRows(raw);
        setRows(parsed);
        setTotal(
          typeof raw.totalRows === 'number' ? raw.totalRows : parsed.length
        );
        setHasMore(raw.hasMore === true);
        setOffset(opts.nextOffset);
        setLetter(opts.nextLetter);
        setError(null);
        fetchedOnce.current = true;
      } catch (e) {
        if (g !== gen.current) return;
        setError(e instanceof Error ? e.message : String(e));
        if (!fetchedOnce.current) setRows([]);
      } finally {
        if (g === gen.current) {
          setLoading(false);
          setMasking(false);
        }
      }
    },
    [category, pageSize, rows.length]
  );

  useEffect(() => {
    const cancel = LibraryUiScheduler.afterPaintThenIdle(() => {
      void load({ nextOffset: 0, nextLetter: letter, mask: false });
    });
    return () => cancel();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [category]);

  const client = getHomeCinemaClient();

  const alphabet = useMemo(
    () => (
      <View style={styles.alphaRow}>
        {LETTERS.map((L) => {
          const active =
            (L === 'All' && !letter) || (letter != null && L === letter);
          return (
            <Pressable
              key={L}
              onPress={() => {
                const next = L === 'All' ? null : L;
                void load({ nextOffset: 0, nextLetter: next, mask: true });
              }}
              style={StyleSheet.flatten([
                styles.alphaChip,
                active && { backgroundColor: accent + '33', borderColor: accent },
              ])}
            >
              <Text
                style={StyleSheet.flatten([
                  styles.alphaText,
                  active && { color: accent },
                ])}
              >
                {L}
              </Text>
            </Pressable>
          );
        })}
      </View>
    ),
    [accent, letter, load]
  );

  if (loading && rows.length === 0) {
    return (
      <View style={styles.center}>
        <HomeCinemaLoader accent={accent} />
      </View>
    );
  }

  if (error && rows.length === 0) {
    return (
      <View style={styles.center}>
        <Text style={styles.error}>{error}</Text>
      </View>
    );
  }

  return (
    <View style={styles.fill}>
      {alphabet}
      <MaskedContentHost masked={masking} accent={accent}>
        <FlatList
          key={`browse-cols-${numColumns}-${category}`}
          data={rows}
          keyExtractor={(it, i) =>
            `${rowTitle(it)}:${String(it.path ?? i)}`
          }
          numColumns={numColumns}
          onScrollBeginDrag={() => LibraryUserPriorityGate.bumpInteraction()}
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
          ListFooterComponent={
            <View style={styles.pager}>
              <Pressable
                disabled={offset <= 0}
                onPress={() =>
                  void load({
                    nextOffset: Math.max(0, offset - pageSize),
                    nextLetter: letter,
                    mask: true,
                  })
                }
                style={styles.pagerBtn}
              >
                <Text style={styles.pagerText}>Prev</Text>
              </Pressable>
              <Text style={styles.pagerMeta}>
                {rows.length === 0
                  ? '0'
                  : `${offset + 1}–${offset + rows.length}`}
                {total > 0 ? ` / ${total}` : ''}
              </Text>
              <Pressable
                disabled={!hasMore}
                onPress={() =>
                  void load({
                    nextOffset: offset + pageSize,
                    nextLetter: letter,
                    mask: true,
                  })
                }
                style={styles.pagerBtn}
              >
                <Text style={styles.pagerText}>Next</Text>
              </Pressable>
            </View>
          }
          renderItem={({ item, index }) => {
            const title = rowTitle(item);
            const sub = rowSubtitle(item);
            const key = title;
            const selected = selectedKey === key;
            const lk = rowPosterLocalKey(item);
            const poster =
              (lk &&
                (() => {
                  const u = client.posterUrl(lk);
                  cachePosterUri(lk, u);
                  return u;
                })()) ||
              rowPosterUrl(item);
            const watchState =
              category === 'tv'
                ? progressIndex.displayForShow(
                    hubEpisodesFromRow(item),
                    Number(item._tvHubRoot) || 0
                  )
                : progressIndex.displayForMovie(item);
            return (
              <CascadeReveal
                index={index}
                generation={`${category}-${letter ?? 'all'}-${offset}`}
              >
              <Pressable
                style={StyleSheet.flatten([
                  {
                    width: cellWidth,
                    borderWidth: selected ? 2 : 0,
                    borderColor: selected ? accent : 'transparent',
                    backgroundColor: 'transparent',
                    borderRadius: BrowseGridMetrics.tileRadius,
                    overflow: 'hidden',
                  },
                ])}
                onPress={() => {
                  gate.select(key);
                  if (gate.content === key) {
                    onOpenRow(item);
                    return;
                  }
                  const unsub = gate.subscribe(() => {
                    if (gate.content === key) {
                      unsub();
                      onOpenRow(item);
                    }
                  });
                }}
              >
                <View style={{ width: '100%', height: posterH }}>
                  {poster ? (
                    <Image
                      source={{ uri: poster }}
                      style={StyleSheet.absoluteFill}
                      contentFit="cover"
                    />
                  ) : (
                    <View
                      style={[
                        StyleSheet.absoluteFill,
                        {
                          alignItems: 'center',
                          justifyContent: 'center',
                          backgroundColor: colors.surface3,
                        },
                      ]}
                    >
                      <Text
                        style={{ color: colors.onSurfaceVariant, fontSize: 28 }}
                      >
                        {title.slice(0, 1)}
                      </Text>
                    </View>
                  )}
                  <LinearGradient
                    colors={['transparent', 'rgba(10,12,18,0.85)']}
                    style={styles.vignette}
                  />
                  <WatchStatusThumbnailOverlay
                    state={watchState}
                    accent={accent}
                    showCountOnWatched={category === 'tv'}
                  />
                </View>
                <Text
                  numberOfLines={2}
                  style={{
                    color: colors.onSurface,
                    fontSize: titleSize,
                    textAlign: 'center',
                    paddingTop: captionPad / 2,
                    paddingHorizontal: 4,
                    fontFamily: 'Exo2_600SemiBold',
                  }}
                >
                  {title}
                </Text>
                {sub ? (
                  <Text
                    numberOfLines={1}
                    style={{
                      color: colors.onSurfaceVariant,
                      fontSize: Math.max(9, titleSize - 2),
                      textAlign: 'center',
                      paddingBottom: 6,
                      paddingHorizontal: 4,
                    }}
                  >
                    {sub}
                  </Text>
                ) : null}
              </Pressable>
              </CascadeReveal>
            );
          }}
        />
      </MaskedContentHost>
    </View>
  );
}

export { moviePrimaryPath };

const styles = StyleSheet.create({
  fill: { flex: 1, backgroundColor: '#0A0C12' },
  center: { flex: 1, alignItems: 'center', justifyContent: 'center' },
  error: { color: '#E86B8A', padding: 24, textAlign: 'center' },
  vignette: {
    position: 'absolute',
    left: 0,
    right: 0,
    bottom: 0,
    height: '42%',
  },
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
  pager: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 16,
    paddingVertical: 16,
  },
  pagerBtn: {
    paddingHorizontal: 14,
    paddingVertical: 10,
    borderRadius: 8,
    borderWidth: 1,
    borderColor: colors.border,
  },
  pagerText: { color: colors.onSurface, fontFamily: 'Exo2_600SemiBold' },
  pagerMeta: { color: colors.onSurfaceVariant, fontSize: 12 },
});
