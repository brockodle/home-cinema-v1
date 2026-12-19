import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  PanResponder,
  StyleSheet,
  Text,
  View,
  type LayoutChangeEvent,
} from 'react-native';
import { colors } from '../theme/tokens';
import {
  measureTrackOriginX,
  scrubFractionFromEvent,
} from './scrubPointer';

function fmt(sec: number): string {
  if (!Number.isFinite(sec) || sec < 0) return '0:00';
  const m = Math.floor(sec / 60);
  const s = Math.floor(sec % 60);
  return `${m}:${s.toString().padStart(2, '0')}`;
}

type Props = {
  positionSec: number;
  durationSec: number;
  accent: string;
  width: number;
  onSeekFraction: (fraction: number) => void;
};

/**
 * Scrubbable music timeline — tap or drag.
 * Re-measures track origin on every press so web clientX math stays accurate.
 */
export function MusicSeekBar({
  positionSec,
  durationSec,
  accent,
  width,
  onSeekFraction,
}: Props) {
  const [scrubFrac, setScrubFrac] = useState<number | null>(null);
  const hitRef = useRef<View>(null);
  const trackW = useRef(Math.max(1, width));
  const trackOriginX = useRef(0);
  const scrubRef = useRef<number | null>(null);
  const onSeekRef = useRef(onSeekFraction);
  onSeekRef.current = onSeekFraction;

  useEffect(() => {
    trackW.current = Math.max(1, width);
  }, [width]);

  const refreshOrigin = useCallback(async () => {
    trackOriginX.current = await measureTrackOriginX(
      hitRef.current,
      trackOriginX.current
    );
  }, []);

  const pan = useRef(
    PanResponder.create({
      onStartShouldSetPanResponder: () => true,
      onMoveShouldSetPanResponder: () => true,
      onPanResponderGrant: (e) => {
        void refreshOrigin();
        const f = scrubFractionFromEvent(
          e,
          trackW.current,
          trackOriginX.current
        );
        scrubRef.current = f;
        setScrubFrac(f);
      },
      onPanResponderMove: (e) => {
        const f = scrubFractionFromEvent(
          e,
          trackW.current,
          trackOriginX.current
        );
        scrubRef.current = f;
        setScrubFrac(f);
      },
      onPanResponderRelease: () => {
        if (scrubRef.current != null) {
          onSeekRef.current(scrubRef.current);
        }
        scrubRef.current = null;
        setScrubFrac(null);
      },
      onPanResponderTerminate: () => {
        scrubRef.current = null;
        setScrubFrac(null);
      },
    })
  ).current;

  const onLayout = (e: LayoutChangeEvent) => {
    trackW.current = Math.max(1, e.nativeEvent.layout.width);
    void refreshOrigin();
  };

  const displayFrac =
    scrubFrac ??
    (durationSec > 0
      ? Math.min(1, Math.max(0, positionSec / durationSec))
      : 0);
  const displayPos =
    scrubFrac != null && durationSec > 0
      ? scrubFrac * durationSec
      : positionSec;

  return (
    <View style={[styles.wrap, { width }]}>
      <View
        ref={hitRef}
        style={styles.hit}
        onLayout={onLayout}
        {...pan.panHandlers}
      >
        <View style={styles.track}>
          <View
            style={[
              styles.fill,
              { width: `${displayFrac * 100}%`, backgroundColor: accent },
            ]}
          />
          <View
            style={[
              styles.thumb,
              {
                left: `${displayFrac * 100}%`,
                backgroundColor: accent,
                borderColor: '#0A0C12',
              },
            ]}
          />
        </View>
      </View>
      <View style={styles.times}>
        <Text style={styles.time}>{fmt(displayPos)}</Text>
        <Text style={styles.time}>{fmt(durationSec)}</Text>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { marginBottom: 12 },
  hit: {
    height: 28,
    justifyContent: 'center',
  },
  track: {
    height: 4,
    backgroundColor: colors.border,
    borderRadius: 2,
    overflow: 'visible',
    position: 'relative',
  },
  fill: { height: '100%', borderRadius: 2 },
  thumb: {
    position: 'absolute',
    top: -5,
    marginLeft: -7,
    width: 14,
    height: 14,
    borderRadius: 7,
    borderWidth: 2,
  },
  times: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    marginTop: 6,
  },
  time: { color: colors.onSurfaceVariant, fontSize: 11 },
});
