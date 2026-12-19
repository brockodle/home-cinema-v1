import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  NativeScrollEvent,
  NativeSyntheticEvent,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { colors } from '../../theme/tokens';
import { seasonHeading } from '../../catalog/tvSeasonEpisode';
import {
  ItemOverflowMenu,
  type OverflowAction,
} from '../menus/ItemOverflowMenu';

const COLS = 4;
const ROWS = 2;
const PAGE_SIZE = COLS * ROWS;
const GUTTER = 10;

type Props = {
  seasons: number[];
  selected: number;
  posterForSeason: (sk: number) => string | null;
  accent: string;
  onSelect: (sk: number) => void;
  onPlaySeason?: (sk: number) => void;
  progressForSeason?: (sk: number) => { watched: number; total: number } | null;
  overflowForSeason?: (sk: number) => OverflowAction[];
};

type SeasonTileProps = {
  seasonKey: number;
  active: boolean;
  accent: string;
  size: number;
  progress: { watched: number; total: number } | null;
  actions: OverflowAction[];
  onSelect: () => void;
  onPlaySeason?: () => void;
};

function SeasonTile({
  seasonKey,
  active,
  accent,
  size,
  progress,
  actions,
  onSelect,
  onPlaySeason,
}: SeasonTileProps) {
  const frac =
    progress && progress.total > 0
      ? Math.min(1, progress.watched / progress.total)
      : 0;
  const countLabel =
    progress && progress.total > 0
      ? `${progress.watched}/${progress.total}`
      : '—';

  return (
    <View
      style={[
        styles.tile,
        { width: size, height: size },
        active && { borderColor: accent, backgroundColor: accent + '18' },
      ]}
      accessibilityRole="button"
      accessibilityState={{ selected: active }}
      accessibilityLabel={seasonHeading(seasonKey)}
    >
      <Pressable
        onPress={onSelect}
        onLongPress={onPlaySeason}
        style={styles.tileMain}
      >
        <Text
          style={[styles.tileTitle, active && { color: accent }]}
          numberOfLines={1}
        >
          {seasonHeading(seasonKey)}
        </Text>
        <Text style={styles.tileCount} numberOfLines={1}>
          {countLabel}
        </Text>
        <View style={styles.progressTrack}>
          <View
            style={[
              styles.progressFill,
              {
                width: `${Math.max(progress && progress.watched > 0 ? 0.04 : 0, frac) * 100}%`,
                backgroundColor: accent,
              },
            ]}
          />
        </View>
      </Pressable>
      {actions.length > 0 ? (
        <ItemOverflowMenu
          actions={actions}
          accent={accent}
          accessibilityLabel={`${seasonHeading(seasonKey)} settings`}
          triggerStyle={styles.settingsTrigger}
        >
          <Text style={[styles.settingsLabel, active && { color: accent }]}>
            settings
          </Text>
        </ItemOverflowMenu>
      ) : (
        <Text style={styles.settingsLabelMuted}>settings</Text>
      )}
    </View>
  );
}

/**
 * Paginated season picker — 4×2 square tiles per page, swipe for the next
 * page (Flutter chip-row replacement; settings live on the tile).
 */
export function TvHubSeasonTabs({
  seasons,
  selected,
  posterForSeason: _posterForSeason,
  accent,
  onSelect,
  onPlaySeason,
  progressForSeason,
  overflowForSeason,
}: Props) {
  const [pageW, setPageW] = useState(0);
  const [pageIndex, setPageIndex] = useState(0);
  const pagerRef = useRef<ScrollView>(null);
  const pageWRef = useRef(0);
  const pagesLenRef = useRef(1);

  const pages = useMemo(() => {
    const out: number[][] = [];
    for (let i = 0; i < seasons.length; i += PAGE_SIZE) {
      out.push(seasons.slice(i, i + PAGE_SIZE));
    }
    return out.length > 0 ? out : [[]];
  }, [seasons]);

  pagesLenRef.current = pages.length;

  const tileSize =
    pageW > 0
      ? Math.floor((pageW - GUTTER * (COLS - 1)) / COLS)
      : 0;

  const setPageFromOffset = (x: number) => {
    const w = pageWRef.current;
    if (w <= 0) return;
    const next = Math.max(
      0,
      Math.min(pagesLenRef.current - 1, Math.round(x / w))
    );
    setPageIndex((prev) => (prev === next ? prev : next));
  };

  const scrollToSelectedPage = (animated: boolean) => {
    const w = pageWRef.current;
    if (w <= 0) return;
    const idx = Math.max(0, seasons.indexOf(selected));
    const targetPage = Math.floor(idx / PAGE_SIZE);
    setPageIndex(targetPage);
    pagerRef.current?.scrollTo({ x: targetPage * w, animated });
  };

  // Initial layout + when the selected season moves to another page.
  useEffect(() => {
    scrollToSelectedPage(false);
    // eslint-disable-next-line react-hooks/exhaustive-deps -- only re-sync on selection / width
  }, [selected, pageW]);

  const onScroll = (e: NativeSyntheticEvent<NativeScrollEvent>) => {
    setPageFromOffset(e.nativeEvent.contentOffset.x);
  };

  const onScrollSettled = (e: NativeSyntheticEvent<NativeScrollEvent>) => {
    setPageFromOffset(e.nativeEvent.contentOffset.x);
  };

  return (
    <View
      style={styles.root}
      onLayout={(e) => {
        const w = Math.round(e.nativeEvent.layout.width);
        if (w > 0 && w !== pageWRef.current) {
          pageWRef.current = w;
          setPageW(w);
        }
      }}
    >
      {pageW > 0 && tileSize > 0 ? (
        <>
          <ScrollView
            ref={pagerRef}
            horizontal
            pagingEnabled
            decelerationRate="fast"
            disableIntervalMomentum
            snapToInterval={pageW}
            snapToAlignment="start"
            disableScrollViewPanResponder={false}
            showsHorizontalScrollIndicator={false}
            scrollEventThrottle={16}
            onScroll={onScroll}
            onScrollEndDrag={onScrollSettled}
            onMomentumScrollEnd={onScrollSettled}
            style={styles.pager}
          >
            {pages.map((page, pi) => (
              <View
                key={`season-page-${pi}`}
                style={[styles.page, { width: pageW }]}
              >
                <View style={[styles.grid, { gap: GUTTER }]}>
                  {page.map((sk) => (
                    <SeasonTile
                      key={sk}
                      seasonKey={sk}
                      active={sk === selected}
                      accent={accent}
                      size={tileSize}
                      progress={progressForSeason?.(sk) ?? null}
                      actions={overflowForSeason?.(sk) ?? []}
                      onSelect={() => onSelect(sk)}
                      onPlaySeason={
                        onPlaySeason ? () => onPlaySeason(sk) : undefined
                      }
                    />
                  ))}
                </View>
              </View>
            ))}
          </ScrollView>
          {pages.length > 1 ? (
            <View style={styles.dots}>
              {pages.map((_, i) => (
                <View
                  key={`dot-${i}`}
                  style={[
                    styles.dot,
                    {
                      backgroundColor:
                        i === pageIndex ? accent : 'rgba(255,255,255,0.22)',
                    },
                  ]}
                />
              ))}
            </View>
          ) : null}
        </>
      ) : (
        <View style={styles.placeholder} />
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  root: { width: '100%', marginBottom: 16 },
  pager: { width: '100%' },
  page: { justifyContent: 'flex-start' },
  grid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    width: '100%',
  },
  placeholder: { height: 120 },
  tile: {
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: 0,
    backgroundColor: colors.surface2,
    paddingHorizontal: 8,
    paddingTop: 10,
    paddingBottom: 8,
    justifyContent: 'space-between',
  },
  tileMain: {
    flex: 1,
    justifyContent: 'flex-start',
  },
  tileTitle: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 13,
  },
  tileCount: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_400Regular',
    fontSize: 12,
    marginTop: 2,
  },
  progressTrack: {
    height: 4,
    width: '100%',
    backgroundColor: 'rgba(255,255,255,0.12)',
    marginTop: 8,
    marginBottom: 4,
    overflow: 'hidden',
  },
  progressFill: {
    height: '100%',
  },
  settingsTrigger: {
    minWidth: 0,
    minHeight: 0,
    alignSelf: 'flex-start',
    paddingVertical: 2,
  },
  settingsLabel: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 11,
    textTransform: 'lowercase',
  },
  settingsLabelMuted: {
    color: 'rgba(255,255,255,0.28)',
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 11,
    textTransform: 'lowercase',
  },
  dots: {
    flexDirection: 'row',
    justifyContent: 'center',
    gap: 6,
    marginTop: 10,
  },
  dot: {
    width: 6,
    height: 6,
    borderRadius: 3,
  },
});
