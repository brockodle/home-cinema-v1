import React from 'react';
import { StyleSheet, Text, View } from 'react-native';
import {
  watchCountLabel,
  watchShowsOverlay,
  type WatchDisplayState,
} from '../catalog/playbackWatchStatus';

type Props = {
  state: WatchDisplayState;
  accent: string;
  /** Show count chip even when fully watched (TV show posters). */
  showCountOnWatched?: boolean;
  progressBarHeight?: number;
};

/** Flutter WatchStatusThumbnailOverlay — bar + count chip + checkmark. */
export function WatchStatusThumbnailOverlay({
  state,
  accent,
  showCountOnWatched = false,
  progressBarHeight = 4,
}: Props) {
  if (!watchShowsOverlay(state)) return null;
  const count = watchCountLabel(state);
  const showCount =
    count != null &&
    (state.kind !== 'watched' || showCountOnWatched);

  return (
    <View style={[StyleSheet.absoluteFill, { pointerEvents: 'none' }]}>
      {state.kind === 'inProgress' ? (
        <View
          style={[
            styles.barTrack,
            { height: progressBarHeight },
          ]}
        >
          <View
            style={{
              width: `${Math.min(1, Math.max(0, state.progress)) * 100}%`,
              height: '100%',
              backgroundColor: accent,
            }}
          />
        </View>
      ) : null}
      {state.kind === 'watched' ? (
        <View style={styles.check}>
          <Text style={styles.checkText}>✓</Text>
        </View>
      ) : null}
      {showCount ? (
        <View
          style={[
            styles.chip,
            {
              bottom:
                state.kind === 'inProgress' ? progressBarHeight + 6 : 6,
            },
          ]}
        >
          <Text style={styles.chipText}>{count}</Text>
        </View>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  barTrack: {
    position: 'absolute',
    left: 0,
    right: 0,
    bottom: 0,
    backgroundColor: 'rgba(0,0,0,0.45)',
  },
  check: {
    position: 'absolute',
    top: 6,
    right: 6,
    width: 26,
    height: 26,
    borderRadius: 13,
    backgroundColor: 'rgba(0,0,0,0.72)',
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.35)',
    alignItems: 'center',
    justifyContent: 'center',
  },
  checkText: { color: '#fff', fontSize: 14 },
  chip: {
    position: 'absolute',
    left: 6,
    paddingHorizontal: 6,
    paddingVertical: 3,
    borderRadius: 4,
    backgroundColor: 'rgba(0,0,0,0.78)',
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.22)',
  },
  chipText: {
    color: '#fff',
    fontSize: 11,
    fontFamily: 'Exo2_600SemiBold',
    letterSpacing: 0.2,
  },
});
