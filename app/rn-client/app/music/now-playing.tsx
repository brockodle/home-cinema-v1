import React, { useMemo } from 'react';
import {
  FlatList,
  Pressable,
  StyleSheet,
  Text,
  useWindowDimensions,
  View,
} from 'react-native';
import { Image } from 'expo-image';
import { Stack, useRouter } from 'expo-router';
import { useMusicPlayback } from '../../src/playback/useMusicPlayback';
import type { MusicTrack } from '../../src/playback/musicPlaybackController';
import { MusicSeekBar } from '../../src/playback/MusicSeekBar';
import { colors } from '../../src/theme/tokens';
import { useLibraryTheme } from '../../src/theme/ThemeProvider';
import { useResponsiveLayout } from '../../src/layout/useResponsiveLayout';
import { safeGoBack } from '../../src/navigation/safeGoBack';

const MUSIC_LIBRARY = '/(library)/music';

function dismissNowPlaying(router: ReturnType<typeof useRouter>) {
  safeGoBack(router, MUSIC_LIBRARY);
}

function fmt(sec: number): string {
  if (!Number.isFinite(sec) || sec < 0) return '0:00';
  const m = Math.floor(sec / 60);
  const s = Math.floor(sec % 60);
  return `${m}:${s.toString().padStart(2, '0')}`;
}

function trackMetaRight(t: MusicTrack): string {
  const parts: string[] = [];
  if (t.durationSec != null && t.durationSec > 0) {
    parts.push(fmt(t.durationSec));
  }
  if (t.fileExtension) {
    parts.push(t.fileExtension.toUpperCase());
  }
  if (t.bitrateKbps != null && t.bitrateKbps > 0) {
    parts.push(`${t.bitrateKbps} kbps`);
  }
  return parts.join(' · ');
}

/** Flutter MusicNowPlayingScreen — art, transport, up-next playlist. */
export default function MusicNowPlayingScreen() {
  const { accent } = useLibraryTheme();
  const router = useRouter();
  const layout = useResponsiveLayout();
  const { width } = useWindowDimensions();
  const np = useMusicPlayback();
  const track = np.track;
  const durationSec =
    np.durationSec > 0
      ? np.durationSec
      : track?.durationSec != null && track.durationSec > 0
        ? track.durationSec
        : 0;

  const artSize = useMemo(() => {
    const ideal = width * (layout.isCompact ? 0.78 : 0.42);
    return Math.round(Math.min(420, Math.max(layout.isCompact ? 220 : 280, ideal)));
  }, [width, layout.isCompact]);

  const listPad = Math.max(20, layout.pagePad + 8);
  const seekW = Math.min(width - listPad * 2, Math.max(artSize, 280));

  const header = (
    <Stack.Screen
      options={{
        title: 'Now Playing',
        // Default stack back dispatches GO_BACK even with empty history
        // (dock open / refresh with nothing playing).
        headerLeft: () => (
          <Pressable
            onPress={() => dismissNowPlaying(router)}
            hitSlop={12}
            accessibilityRole="button"
            accessibilityLabel="Back"
            style={{ paddingHorizontal: 4, paddingVertical: 8 }}
          >
            <Text style={{ color: accent, fontSize: 16 }}>‹ Back</Text>
          </Pressable>
        ),
        headerRight: () => (
          <Pressable
            onPress={() => {
              np.stop();
              dismissNowPlaying(router);
            }}
            hitSlop={12}
            accessibilityRole="button"
            accessibilityLabel="Stop playback"
            style={{ paddingHorizontal: 8, paddingVertical: 8 }}
          >
            <Text style={{ color: accent, fontSize: 16 }}>Stop</Text>
          </Pressable>
        ),
      }}
    />
  );

  if (!track) {
    return (
      <View style={styles.center}>
        {header}
        <Text style={styles.empty}>Nothing playing</Text>
        <Pressable onPress={() => dismissNowPlaying(router)} hitSlop={12}>
          <Text style={{ color: accent }}>Back to Music</Text>
        </Pressable>
      </View>
    );
  }

  return (
    <View style={styles.fill}>
      {header}
      <View style={[styles.hero, { paddingHorizontal: listPad }]}>
        {track.posterUri ? (
          <Image
            source={{ uri: track.posterUri }}
            style={{ width: artSize, height: artSize, marginBottom: 20 }}
            contentFit="cover"
          />
        ) : (
          <View
            style={[
              styles.artEmpty,
              { width: artSize, height: artSize, marginBottom: 20 },
            ]}
          />
        )}
        <Text style={styles.title}>{track.title}</Text>
        <Text style={styles.sub}>
          {[track.artist, track.album].filter(Boolean).join(' · ')}
        </Text>

        <MusicSeekBar
          positionSec={np.positionSec}
          durationSec={durationSec}
          accent={accent}
          width={seekW}
          onSeekFraction={(f) => np.seekToFraction(f)}
        />

        <View style={styles.transport}>
          <Pressable
            onPress={() => np.toggleShuffle()}
            style={styles.tBtn}
            hitSlop={10}
            accessibilityRole="button"
            accessibilityLabel="Shuffle"
          >
            <Text
              style={{
                color: np.shuffle ? accent : colors.onSurfaceVariant,
                fontSize: 20,
              }}
            >
              ⇄
            </Text>
          </Pressable>
          <Pressable
            onPress={() => void np.skipPrevious()}
            style={styles.tBtn}
            hitSlop={10}
            accessibilityRole="button"
            accessibilityLabel="Previous"
          >
            <Text style={styles.tIcon}>⏮</Text>
          </Pressable>
          <Pressable
            onPress={() => np.togglePlayPause()}
            style={[styles.play, { backgroundColor: accent }]}
            hitSlop={6}
            accessibilityRole="button"
            accessibilityLabel={np.playing ? 'Pause' : 'Play'}
          >
            <Text style={styles.playText}>{np.playing ? '❚❚' : '▶'}</Text>
          </Pressable>
          <Pressable
            onPress={() => void np.skipNext()}
            style={styles.tBtn}
            hitSlop={10}
            accessibilityRole="button"
            accessibilityLabel="Next"
          >
            <Text style={styles.tIcon}>⏭</Text>
          </Pressable>
          <Pressable
            onPress={() => np.cycleRepeat()}
            style={styles.tBtn}
            hitSlop={10}
            accessibilityRole="button"
            accessibilityLabel={`Repeat ${np.repeat}`}
          >
            <Text
              style={{
                color:
                  np.repeat === 'off' ? colors.onSurfaceVariant : accent,
                fontSize: 18,
                fontFamily: 'Exo2_600SemiBold',
              }}
            >
              {np.repeat === 'one' ? '🔂' : np.repeat === 'all' ? '🔁' : '↻'}
            </Text>
          </Pressable>
        </View>
      </View>

      <Text style={[styles.upNext, { paddingHorizontal: listPad }]}>
        Up next
      </Text>
      <View style={[styles.tableHeader, { paddingHorizontal: listPad }]}>
        <Text style={[styles.colNum, styles.headerLabel]}>#</Text>
        <Text style={[styles.colTitle, styles.headerLabel]}>Title</Text>
        <Text style={[styles.colMeta, styles.headerLabel]}>Info</Text>
      </View>
      <FlatList
        data={np.queue}
        keyExtractor={(t, i) => `${t.path}:${i}`}
        contentContainerStyle={{
          paddingHorizontal: listPad,
          paddingBottom: 48,
        }}
        renderItem={({ item, index }) => {
          const active = index === np.index;
          const meta = trackMetaRight(item);
          return (
            <Pressable
              style={[
                styles.row,
                active && { backgroundColor: accent + '22' },
              ]}
              onPress={() => np.playAt(index)}
            >
              <Text
                style={[
                  styles.colNum,
                  active && { color: accent, fontFamily: 'Exo2_600SemiBold' },
                ]}
              >
                {item.trackNumber != null && item.trackNumber > 0
                  ? String(item.trackNumber)
                  : '—'}
              </Text>
              <View style={styles.colTitle}>
                <Text
                  style={[
                    styles.rowTitle,
                    active && { color: accent },
                  ]}
                  numberOfLines={1}
                >
                  {item.title}
                </Text>
                <Text style={styles.rowSub} numberOfLines={1}>
                  {item.album ?? item.artist ?? ''}
                </Text>
              </View>
              <Text style={styles.colMeta} numberOfLines={2}>
                {meta || '—'}
              </Text>
            </Pressable>
          );
        }}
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
    gap: 12,
  },
  empty: { color: colors.onSurfaceVariant },
  hero: { alignItems: 'center', paddingTop: 20 },
  artEmpty: { backgroundColor: colors.surface3 },
  title: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_700Bold',
    fontSize: 24,
    textAlign: 'center',
  },
  sub: {
    color: colors.onSurfaceVariant,
    marginTop: 6,
    marginBottom: 16,
    textAlign: 'center',
  },
  transport: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 16,
    marginBottom: 20,
    zIndex: 2,
  },
  tBtn: {
    minWidth: 48,
    minHeight: 48,
    alignItems: 'center',
    justifyContent: 'center',
  },
  tIcon: { color: colors.onSurface, fontSize: 20 },
  play: {
    width: 56,
    height: 56,
    borderRadius: 28,
    alignItems: 'center',
    justifyContent: 'center',
  },
  playText: { fontSize: 22, color: '#0A0C12' },
  upNext: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_600SemiBold',
    fontSize: 16,
    marginBottom: 6,
  },
  tableHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingBottom: 6,
    gap: 10,
  },
  headerLabel: {
    color: colors.onSurfaceVariant,
    fontSize: 11,
    fontFamily: 'Exo2_600SemiBold',
    letterSpacing: 0.3,
  },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingVertical: 10,
    paddingHorizontal: 4,
    gap: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
    borderBottomColor: colors.border,
  },
  colNum: {
    width: 36,
    textAlign: 'right',
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_400Regular',
    fontSize: 14,
  },
  colTitle: { flex: 1, minWidth: 0 },
  colMeta: {
    width: 128,
    textAlign: 'right',
    color: colors.onSurfaceVariant,
    fontSize: 11,
    fontFamily: 'Exo2_400Regular',
    lineHeight: 15,
  },
  rowTitle: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 14,
  },
  rowSub: { color: colors.onSurfaceVariant, fontSize: 12, marginTop: 2 },
});
