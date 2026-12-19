import React from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { Image } from 'expo-image';
import { usePathname, useRouter } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useMusicPlayback } from '../playback/useMusicPlayback';
import { colors, SECTION_ACCENTS } from '../theme/tokens';

/**
 * Flutter `_MusicMiniPlayer` — only when a track is actively playing (or paused
 * after a successful start). Hidden during loadInFlight so the same pointer-up
 * that started playAlbum cannot hit ▶/⏭/✕ and abort audio.play().
 */
export function PlaybackDockOverlay() {
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const pathname = usePathname();
  const np = useMusicPlayback();
  const accent = SECTION_ACCENTS.music;

  if (pathname?.includes('/player')) return null;
  if (pathname?.includes('/music/now-playing')) return null;

  const track = np.track;
  if (!track) return null;
  // Mount only after a successful play() and never while a load is in flight.
  // RN-web ignores pointerEvents as a prop; mounting mid-click let mouseup hit
  // ⏭/✕/❚❚ and abort audio.play() or skip to the next track.
  if (!np.sessionArmed || np.loadInFlight) return null;

  const frac =
    np.durationSec > 0 ? Math.min(1, np.positionSec / np.durationSec) : 0;

  return (
    <View
      style={[
        styles.dock,
        {
          paddingBottom: Math.max(12, insets.bottom),
          borderTopColor: colors.border,
          // RN-web: pointerEvents must be on style (prop is deprecated / ignored).
          pointerEvents: 'box-none',
        },
      ]}
    >
      <View style={styles.mini}>
        <Pressable
          style={styles.metaHit}
          onPress={() => router.push('/music/now-playing')}
          accessibilityRole="button"
          accessibilityLabel="Open now playing"
        >
          {track.posterUri ? (
            <Image
              source={{ uri: track.posterUri }}
              style={styles.thumb}
              contentFit="cover"
            />
          ) : (
            <View
              style={[styles.thumb, { backgroundColor: colors.surface3 }]}
            />
          )}
          <View style={{ flex: 1 }}>
            <Text numberOfLines={1} style={styles.title}>
              {track.title}
            </Text>
            <Text numberOfLines={1} style={styles.sub}>
              {track.artist ?? track.album ?? ''}
            </Text>
            <View style={styles.seek}>
              <View
                style={[
                  styles.seekFill,
                  { width: `${frac * 100}%`, backgroundColor: accent },
                ]}
              />
            </View>
          </View>
        </Pressable>
        <Pressable
          style={[styles.playBtn, { backgroundColor: accent }]}
          hitSlop={8}
          onPress={() => np.togglePlayPause()}
          accessibilityRole="button"
          accessibilityLabel={np.playing ? 'Pause' : 'Play'}
        >
          <Text style={styles.playGlyph}>{np.playing ? '❚❚' : '▶'}</Text>
        </Pressable>
        <Pressable
          style={styles.ctrl}
          hitSlop={8}
          onPress={() => {
            void np.skipNext().catch(() => undefined);
          }}
          accessibilityRole="button"
          accessibilityLabel="Next track"
        >
          <Text style={styles.skipGlyph}>⏭</Text>
        </Pressable>
        <Pressable
          style={styles.ctrl}
          hitSlop={8}
          onPress={() => np.stop()}
          accessibilityRole="button"
          accessibilityLabel="Stop and close mini player"
        >
          <Text style={styles.closeGlyph}>✕</Text>
        </Pressable>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  dock: {
    position: 'absolute',
    left: 0,
    right: 0,
    bottom: 0,
    backgroundColor: 'rgba(20,24,32,0.96)',
    borderTopWidth: StyleSheet.hairlineWidth,
    paddingHorizontal: 12,
    paddingTop: 8,
    zIndex: 30,
  },
  mini: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    minHeight: 56,
  },
  metaHit: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    minHeight: 48,
  },
  thumb: { width: 48, height: 48, borderRadius: 0 },
  title: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 13,
  },
  sub: { color: colors.onSurfaceVariant, fontSize: 11, marginTop: 2 },
  seek: {
    height: 3,
    backgroundColor: colors.border,
    marginTop: 6,
    borderRadius: 2,
    overflow: 'hidden',
  },
  seekFill: { height: '100%' },
  playBtn: {
    minWidth: 44,
    minHeight: 44,
    borderRadius: 8,
    alignItems: 'center',
    justifyContent: 'center',
  },
  playGlyph: {
    color: '#0A0C12',
    fontSize: 16,
    fontWeight: '700',
  },
  ctrl: {
    minWidth: 44,
    minHeight: 44,
    alignItems: 'center',
    justifyContent: 'center',
  },
  skipGlyph: { color: colors.onSurface, fontSize: 18 },
  closeGlyph: {
    color: colors.onSurfaceVariant,
    fontSize: 18,
    fontWeight: '600',
  },
});
