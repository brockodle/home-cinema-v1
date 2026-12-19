import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  PanResponder,
  Pressable,
  StyleSheet,
  Text,
  View,
  type LayoutChangeEvent,
} from 'react-native';
import {
  measureTrackOriginX,
  scrubFractionFromEvent,
} from './scrubPointer';

function fmt(sec: number): string {
  if (!Number.isFinite(sec) || sec < 0) return '0:00';
  const h = Math.floor(sec / 3600);
  const m = Math.floor((sec % 3600) / 60);
  const s = Math.floor(sec % 60);
  if (h > 0)
    return `${h}:${m.toString().padStart(2, '0')}:${s.toString().padStart(2, '0')}`;
  return `${m}:${s.toString().padStart(2, '0')}`;
}

type Props = {
  position: number;
  duration: number;
  /** 0–1 buffered fraction when known. */
  bufferFraction?: number;
  playing: boolean;
  accent: string;
  onPlayPause: () => void;
  onSeek: (sec: number) => void;
  onCast?: () => void;
  remuxHint?: boolean;
  transportLabel?: string | null;
  volume?: number;
  onVolume?: (v: number) => void;
  /** Dense layout for phone stage (~≲90px). */
  compact?: boolean;
};

/**
 * Flutter TransportBar — scrub thumb, buffer underlay, play/pause, ±10s, times.
 * Uses scrubRef + measured origin so web taps seek accurately (not start/end).
 */
export function TransportBar({
  position,
  duration,
  bufferFraction = 0,
  playing,
  accent,
  onPlayPause,
  onSeek,
  onCast,
  remuxHint,
  transportLabel,
  volume,
  onVolume,
  compact = false,
}: Props) {
  const [scrubLocal, setScrubLocal] = useState<number | null>(null);
  const hitRef = useRef<View>(null);
  const trackW = useRef(1);
  const trackOriginX = useRef(0);
  const scrubRef = useRef<number | null>(null);
  const durationRef = useRef(duration);
  const onSeekRef = useRef(onSeek);
  durationRef.current = duration;
  onSeekRef.current = onSeek;

  const refreshOrigin = useCallback(async () => {
    trackOriginX.current = await measureTrackOriginX(
      hitRef.current,
      trackOriginX.current
    );
  }, []);

  useEffect(() => {
    void refreshOrigin();
  }, [refreshOrigin]);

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
        const dur = durationRef.current;
        const t = dur > 0 ? f * dur : 0;
        scrubRef.current = t;
        setScrubLocal(t);
      },
      onPanResponderMove: (e) => {
        const f = scrubFractionFromEvent(
          e,
          trackW.current,
          trackOriginX.current
        );
        const dur = durationRef.current;
        const t = dur > 0 ? f * dur : 0;
        scrubRef.current = t;
        setScrubLocal(t);
      },
      onPanResponderRelease: () => {
        if (scrubRef.current != null) {
          onSeekRef.current(scrubRef.current);
        }
        scrubRef.current = null;
        setScrubLocal(null);
      },
      onPanResponderTerminate: () => {
        scrubRef.current = null;
        setScrubLocal(null);
      },
    })
  ).current;

  const onLayout = (e: LayoutChangeEvent) => {
    trackW.current = Math.max(1, e.nativeEvent.layout.width);
    void refreshOrigin();
  };

  const displayPos = scrubLocal ?? position;
  const frac =
    duration > 0 ? Math.min(1, Math.max(0, displayPos / duration)) : 0;
  const buf = Math.min(1, Math.max(0, bufferFraction));

  const metaLine =
    transportLabel || remuxHint
      ? [transportLabel, remuxHint ? 'Scrub may remux' : null]
          .filter(Boolean)
          .join(' · ')
      : null;

  if (compact) {
    return (
      <View style={styles.wrapCompact}>
        {metaLine ? (
          <Text style={styles.hintCompact} numberOfLines={1}>
            {metaLine}
          </Text>
        ) : null}
        <View style={styles.scrubRow}>
          <Text style={styles.timeCompact}>{fmt(displayPos)}</Text>
          <View
            ref={hitRef}
            style={styles.trackHitCompact}
            onLayout={onLayout}
            {...pan.panHandlers}
          >
            <View style={styles.track}>
              <View style={[styles.buffer, { width: `${buf * 100}%` }]} />
              <View
                style={[
                  styles.fill,
                  { width: `${frac * 100}%`, backgroundColor: accent },
                ]}
              />
              <View
                style={[
                  styles.thumbCompact,
                  {
                    left: `${frac * 100}%`,
                    backgroundColor: accent,
                    marginLeft: -6,
                  },
                ]}
              />
            </View>
          </View>
          <Text style={styles.timeCompact}>{fmt(duration)}</Text>
        </View>
        <View style={styles.rowCompact}>
          <Pressable
            style={styles.btnCompact}
            hitSlop={6}
            onPress={() => onSeek(Math.max(0, position - 10))}
          >
            <Text style={styles.btnTextCompact}>−10</Text>
          </Pressable>
          <Pressable
            style={[styles.playCompact, { backgroundColor: accent }]}
            hitSlop={4}
            onPress={onPlayPause}
          >
            <Text style={styles.playTextCompact}>
              {playing ? '❚❚' : '▶'}
            </Text>
          </Pressable>
          <Pressable
            style={styles.btnCompact}
            hitSlop={6}
            onPress={() =>
              onSeek(Math.min(duration || position + 10, position + 10))
            }
          >
            <Text style={styles.btnTextCompact}>+10</Text>
          </Pressable>
          {onCast ? (
            <Pressable style={styles.btnCompact} hitSlop={6} onPress={onCast}>
              <Text style={styles.btnTextCompact}>TV</Text>
            </Pressable>
          ) : null}
          {onVolume != null && volume != null ? (
            <Pressable
              style={styles.btnCompact}
              hitSlop={6}
              onPress={() => onVolume(volume > 0.05 ? 0 : 1)}
            >
              <Text style={styles.btnTextCompact}>
                {volume > 0.05 ? 'Vol' : 'Mute'}
              </Text>
            </Pressable>
          ) : null}
        </View>
      </View>
    );
  }

  return (
    <View style={styles.wrap}>
      {(transportLabel || remuxHint) && (
        <View style={styles.metaRow}>
          {transportLabel ? (
            <View style={styles.chip}>
              <Text style={styles.chipText}>{transportLabel}</Text>
            </View>
          ) : null}
          {remuxHint ? (
            <Text style={styles.hint}>Scrub may restart remux</Text>
          ) : null}
        </View>
      )}

      <View
        ref={hitRef}
        style={styles.trackHit}
        onLayout={onLayout}
        {...pan.panHandlers}
      >
        <View style={styles.track}>
          <View style={[styles.buffer, { width: `${buf * 100}%` }]} />
          <View
            style={[
              styles.fill,
              { width: `${frac * 100}%`, backgroundColor: accent },
            ]}
          />
          <View
            style={[
              styles.thumb,
              {
                left: `${frac * 100}%`,
                backgroundColor: accent,
                marginLeft: -7,
              },
            ]}
          />
        </View>
      </View>

      <View style={styles.times}>
        <Text style={styles.time}>{fmt(displayPos)}</Text>
        <Text style={styles.time}>{fmt(duration)}</Text>
      </View>

      <View style={styles.row}>
        <Pressable
          style={styles.btn}
          onPress={() => onSeek(Math.max(0, position - 10))}
        >
          <Text style={styles.btnText}>↺10</Text>
        </Pressable>
        <Pressable
          style={[styles.play, { backgroundColor: accent }]}
          onPress={onPlayPause}
        >
          <Text style={styles.playText}>{playing ? '❚❚' : '▶'}</Text>
        </Pressable>
        <Pressable
          style={styles.btn}
          onPress={() =>
            onSeek(Math.min(duration || position + 10, position + 10))
          }
        >
          <Text style={styles.btnText}>10↻</Text>
        </Pressable>
        {onCast ? (
          <Pressable style={styles.btn} onPress={onCast}>
            <Text style={styles.btnText}>📡</Text>
          </Pressable>
        ) : null}
        {onVolume != null && volume != null ? (
          <Pressable
            style={styles.btn}
            onPress={() => onVolume(volume > 0.05 ? 0 : 1)}
          >
            <Text style={styles.btnText}>{volume > 0.05 ? '🔊' : '🔇'}</Text>
          </Pressable>
        ) : null}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { gap: 6, paddingHorizontal: 12, paddingBottom: 10 },
  wrapCompact: {
    gap: 4,
    paddingHorizontal: 10,
    paddingTop: 4,
    paddingBottom: 6,
  },
  metaRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    marginBottom: 2,
  },
  chip: {
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: 6,
    backgroundColor: 'rgba(255,255,255,0.12)',
  },
  chipText: {
    color: '#C8CDD8',
    fontSize: 11,
    fontFamily: 'Exo2_600SemiBold',
  },
  hint: { color: '#A8B0C0', fontSize: 11, fontFamily: 'Exo2_400Regular' },
  hintCompact: {
    color: '#A8B0C0',
    fontSize: 10,
    fontFamily: 'Exo2_400Regular',
    paddingHorizontal: 2,
  },
  scrubRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  trackHit: { height: 28, justifyContent: 'center' },
  trackHitCompact: { flex: 1, height: 22, justifyContent: 'center' },
  track: {
    height: 4,
    borderRadius: 2,
    backgroundColor: 'rgba(255,255,255,0.22)',
    overflow: 'visible',
    position: 'relative',
  },
  buffer: {
    position: 'absolute',
    left: 0,
    top: 0,
    bottom: 0,
    backgroundColor: 'rgba(255,255,255,0.35)',
    borderRadius: 2,
  },
  fill: {
    position: 'absolute',
    left: 0,
    top: 0,
    bottom: 0,
    borderRadius: 2,
  },
  thumb: {
    position: 'absolute',
    top: -5,
    width: 14,
    height: 14,
    borderRadius: 7,
  },
  thumbCompact: {
    position: 'absolute',
    top: -4,
    width: 12,
    height: 12,
    borderRadius: 6,
  },
  times: {
    flexDirection: 'row',
    justifyContent: 'space-between',
  },
  time: { color: '#C8CDD8', fontSize: 12, fontFamily: 'Exo2_600SemiBold' },
  timeCompact: {
    color: '#C8CDD8',
    fontSize: 11,
    fontFamily: 'Exo2_600SemiBold',
    minWidth: 36,
  },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 12,
    marginTop: 4,
  },
  rowCompact: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
  },
  btn: {
    minWidth: 44,
    minHeight: 44,
    borderRadius: 10,
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.3)',
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 10,
  },
  btnCompact: {
    minWidth: 36,
    minHeight: 36,
    borderRadius: 8,
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.3)',
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 8,
  },
  btnText: { color: '#fff', fontSize: 14, fontFamily: 'Exo2_600SemiBold' },
  btnTextCompact: {
    color: '#fff',
    fontSize: 12,
    fontFamily: 'Exo2_600SemiBold',
  },
  play: {
    minWidth: 56,
    minHeight: 48,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 16,
  },
  playCompact: {
    minWidth: 40,
    minHeight: 40,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 12,
  },
  playText: {
    color: '#0A0C12',
    fontSize: 16,
    fontFamily: 'Exo2_600SemiBold',
  },
  playTextCompact: {
    color: '#0A0C12',
    fontSize: 14,
    fontFamily: 'Exo2_600SemiBold',
  },
});
