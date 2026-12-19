import React, { useEffect, useRef, useState } from 'react';
import {
  Animated,
  Pressable,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import { colors } from '../../theme/tokens';
import {
  episodeOverviewSnippet,
  seasonEpisodeSubhead,
  tvEpisodePrimaryTitleForMap,
} from '../../catalog/tvEpisodeDisplay';
import { episodeThumbUri } from '../../catalog/catalogImages';
import { TvSeasonMotion } from '../../navigation/tvSeasonMotion';
import { useNativeDriver } from '../../navigation/useNativeDriver';
import { TvEpisodeGridMetrics } from '../../layout/breakpoints';
import { GatedRemoteImage } from '../GatedRemoteImage';
import {
  ItemOverflowMenu,
  type OverflowAction,
} from '../menus/ItemOverflowMenu';

type Props = {
  episode: Record<string, unknown>;
  seriesPoster?: Record<string, unknown> | null;
  accent: string;
  cascadeIndex: number;
  staggerMs: number;
  phase: 'idle' | 'fadeOut' | 'loading' | 'cascadeIn';
  cardWidth: number;
  /** Season / content generation — cancels stale still loads. */
  imageGeneration?: number;
  onPlay: () => void;
  onOpenDetails: () => void;
  overflowActions: OverflowAction[];
};

/** Flutter episode grid card — still + play fab + watched check. */
export function TvHubEpisodeTile({
  episode,
  seriesPoster,
  accent,
  cascadeIndex,
  staggerMs,
  phase,
  cardWidth,
  imageGeneration = 0,
  onPlay,
  onOpenDetails,
  overflowActions,
}: Props) {
  const opacity = useRef(new Animated.Value(1)).current;
  const [visible, setVisible] = useState(true);
  const title = tvEpisodePrimaryTitleForMap(episode);
  const sub = seasonEpisodeSubhead(episode);
  const snippet = episodeOverviewSnippet(episode);
  const still = episodeThumbUri(episode, seriesPoster);
  const watched =
    episode.watched === true ||
    episode.played === true ||
    (typeof episode.positionSec === 'number' &&
      typeof episode.durationSec === 'number' &&
      episode.durationSec > 0 &&
      episode.positionSec / episode.durationSec >= 0.9);
  const stillH = Math.round(cardWidth * (9 / 16));

  useEffect(() => {
    // No cascade / fade — tiles stay fully visible (interaction-first).
    opacity.setValue(1);
    setVisible(true);
  }, [phase, opacity]);

  return (
    <Animated.View style={{ opacity, width: cardWidth, marginBottom: 16 }}>
      {visible ? (
        <Pressable onPress={onOpenDetails}>
          <View style={[styles.stillBox, { height: stillH }]}>
            {still ? (
              <GatedRemoteImage
                uri={still}
                style={StyleSheet.absoluteFill}
                contentFit="cover"
                generation={imageGeneration}
              />
            ) : (
              <View
                style={[StyleSheet.absoluteFill, { backgroundColor: colors.surface3 }]}
              />
            )}
            {watched ? (
              <View style={styles.watched}>
                <Text style={styles.watchedText}>✓</Text>
              </View>
            ) : null}
            <Pressable
              style={styles.playFab}
              onPress={(e) => {
                e?.stopPropagation?.();
                onPlay();
              }}
            >
              <Text style={styles.playFabText}>▶</Text>
            </Pressable>
            <View style={styles.overflow}>
              <ItemOverflowMenu actions={overflowActions} accent={accent} />
            </View>
          </View>
          <Text style={styles.title} numberOfLines={2}>
            {title}
          </Text>
          <Text style={styles.sub}>{sub}</Text>
          {snippet ? (
            <Text
              style={styles.snippet}
              numberOfLines={cardWidth < 200 ? 1 : 2}
            >
              {snippet}
            </Text>
          ) : null}
        </Pressable>
      ) : (
        <View style={{ height: stillH + 64 }} />
      )}
    </Animated.View>
  );
}

/** Helper for parent layouts — Flutter max-cross-extent fill across the window. */
export function episodeGridMetrics(
  viewportWidth: number,
  horizontalPad = 20,
  gap = TvEpisodeGridMetrics.gutter
): { cols: number; cardWidth: number } {
  const cols = TvEpisodeGridMetrics.columnCount(viewportWidth, horizontalPad);
  const gut = gap;
  const inner = Math.max(0, viewportWidth - horizontalPad * 2);
  const cardWidth = Math.max(
    TvEpisodeGridMetrics.minCrossExtent,
    (inner - gut * (cols - 1)) / cols
  );
  return { cols, cardWidth };
}

export function useEpisodeCardWidth(
  horizontalPad = 20,
  gap = TvEpisodeGridMetrics.gutter
): number {
  const { width } = useWindowDimensions();
  return episodeGridMetrics(width, horizontalPad, gap).cardWidth;
}

const styles = StyleSheet.create({
  stillBox: {
    width: '100%',
    backgroundColor: colors.surface2,
    overflow: 'hidden',
    marginBottom: 8,
    position: 'relative',
  },
  playFab: {
    position: 'absolute',
    right: 10,
    bottom: 10,
    width: 36,
    height: 36,
    borderRadius: 18,
    backgroundColor: 'rgba(255,255,255,0.92)',
    alignItems: 'center',
    justifyContent: 'center',
  },
  playFabText: { color: '#0A0C12', fontSize: 13, marginLeft: 2 },
  watched: {
    position: 'absolute',
    top: 8,
    right: 8,
    width: 28,
    height: 28,
    borderRadius: 14,
    backgroundColor: 'rgba(10,12,18,0.7)',
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.5)',
    alignItems: 'center',
    justifyContent: 'center',
  },
  watchedText: { color: '#7DCEA0', fontSize: 14 },
  overflow: { position: 'absolute', top: 4, left: 4 },
  title: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 15,
  },
  sub: { color: colors.onSurfaceVariant, fontSize: 12, marginTop: 2 },
  snippet: {
    color: colors.onSurfaceVariant,
    fontSize: 12,
    lineHeight: 16,
    marginTop: 4,
  },
});
