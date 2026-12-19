import React, { useEffect, useRef } from 'react';
import { Platform, StyleSheet, View, type ViewStyle } from 'react-native';

export type Html5MediaStats = {
  position: number;
  duration: number;
  bufferFraction: number;
  seekable: boolean;
};

type Props = {
  url: string;
  style?: ViewStyle;
  playing: boolean;
  volume?: number;
  /** WebVTT blob URL for &lt;track&gt;. */
  textTrackUrl?: string | null;
  onReady?: () => void;
  onError?: () => void;
  onPlayingChange?: (playing: boolean) => void;
  onStats?: (s: Html5MediaStats) => void;
  seekRef?: React.MutableRefObject<((sec: number) => void) | null>;
  playPauseRef?: React.MutableRefObject<((play: boolean) => void) | null>;
  volumeRef?: React.MutableRefObject<((v: number) => void) | null>;
};

function readBufferFraction(video: HTMLVideoElement): number {
  try {
    const b = video.buffered;
    if (!b || b.length === 0) return 0;
    const end = b.end(b.length - 1);
    const d = video.duration;
    if (!Number.isFinite(d) || d <= 0) return 0;
    return Math.min(1, Math.max(0, end / d));
  } catch {
    return 0;
  }
}

function isSeekable(video: HTMLVideoElement): boolean {
  try {
    const s = video.seekable;
    if (!s || s.length === 0) return false;
    const end = s.end(s.length - 1);
    const start = s.start(0);
    const d = video.duration;
    // Live remux often exposes only the buffered window as "seekable".
    // Treat as Range-scrubbable only when the window covers most of the timeline
    // (warm cast spool / progressive MP4).
    if (Number.isFinite(d) && d > 2) {
      return end >= d * 0.85;
    }
    return end - start > 1;
  } catch {
    return false;
  }
}

/**
 * Stable HTML5 &lt;video&gt; for Expo web. Avoids expo-video remount freezes.
 */
export function Html5VideoSurface({
  url,
  style,
  playing,
  volume = 1,
  textTrackUrl,
  onReady,
  onError,
  onPlayingChange,
  onStats,
  seekRef,
  playPauseRef,
  volumeRef,
}: Props) {
  const hostRef = useRef<View>(null);
  const videoRef = useRef<HTMLVideoElement | null>(null);
  const trackElRef = useRef<HTMLTrackElement | null>(null);
  const onReadyRef = useRef(onReady);
  const onErrorRef = useRef(onError);
  const onPlayingChangeRef = useRef(onPlayingChange);
  const onStatsRef = useRef(onStats);
  onReadyRef.current = onReady;
  onErrorRef.current = onError;
  onPlayingChangeRef.current = onPlayingChange;
  onStatsRef.current = onStats;

  useEffect(() => {
    if (Platform.OS !== 'web') return;
    const host = hostRef.current as unknown as HTMLElement | null;
    if (!host) return;

    const video = document.createElement('video');
    video.src = url;
    video.playsInline = true;
    video.autoplay = true;
    video.controls = false;
    video.preload = 'auto';
    video.crossOrigin = 'anonymous';
    video.volume = Math.max(0, Math.min(1, volume));
    video.style.width = '100%';
    video.style.height = '100%';
    video.style.objectFit = 'contain';
    video.style.background = '#000';
    // Let RN overlay chrome receive taps (video would otherwise steal them).
    video.style.pointerEvents = 'none';
    host.appendChild(video);
    videoRef.current = video;

    const emitStats = () => {
      onStatsRef.current?.({
        position: video.currentTime || 0,
        duration: Number.isFinite(video.duration) ? video.duration : 0,
        bufferFraction: readBufferFraction(video),
        seekable: isSeekable(video),
      });
    };

    const onCanPlay = () => {
      onReadyRef.current?.();
      emitStats();
    };
    const onPlay = () => onPlayingChangeRef.current?.(true);
    const onPause = () => onPlayingChangeRef.current?.(false);
    const onTimeUpdate = () => emitStats();
    const onProgress = () => emitStats();
    const onErr = () => onErrorRef.current?.();
    video.addEventListener('canplay', onCanPlay);
    video.addEventListener('play', onPlay);
    video.addEventListener('pause', onPause);
    video.addEventListener('timeupdate', onTimeUpdate);
    video.addEventListener('progress', onProgress);
    video.addEventListener('error', onErr);

    if (seekRef) {
      seekRef.current = (sec: number) => {
        if (!Number.isFinite(sec)) return;
        try {
          const d = Number.isFinite(video.duration) ? video.duration : 0;
          const target =
            d > 0 ? Math.max(0, Math.min(sec, Math.max(0, d - 0.15))) : Math.max(0, sec);
          const anyVideo = video as HTMLVideoElement & {
            fastSeek?: (t: number) => void;
          };
          if (typeof anyVideo.fastSeek === 'function') {
            anyVideo.fastSeek(target);
          } else {
            video.currentTime = target;
          }
        } catch {
          /* live stream may reject */
        }
      };
    }
    if (playPauseRef) {
      playPauseRef.current = (play: boolean) => {
        if (play) void video.play().catch(() => undefined);
        else video.pause();
      };
    }
    if (volumeRef) {
      volumeRef.current = (v: number) => {
        video.volume = Math.max(0, Math.min(1, v));
        video.muted = v <= 0.001;
      };
    }

    void video.play().catch(() => undefined);

    return () => {
      video.removeEventListener('canplay', onCanPlay);
      video.removeEventListener('play', onPlay);
      video.removeEventListener('pause', onPause);
      video.removeEventListener('timeupdate', onTimeUpdate);
      video.removeEventListener('progress', onProgress);
      video.removeEventListener('error', onErr);
      video.pause();
      video.removeAttribute('src');
      video.load();
      video.remove();
      videoRef.current = null;
      trackElRef.current = null;
      if (seekRef) seekRef.current = null;
      if (playPauseRef) playPauseRef.current = null;
      if (volumeRef) volumeRef.current = null;
    };
    // volume applied separately
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [url, seekRef, playPauseRef, volumeRef]);

  useEffect(() => {
    const v = videoRef.current;
    if (!v) return;
    if (playing && v.paused) void v.play().catch(() => undefined);
    if (!playing && !v.paused) v.pause();
  }, [playing]);

  useEffect(() => {
    const v = videoRef.current;
    if (!v) return;
    v.volume = Math.max(0, Math.min(1, volume));
    v.muted = volume <= 0.001;
  }, [volume]);

  useEffect(() => {
    const v = videoRef.current;
    if (!v || Platform.OS !== 'web') return;
    if (trackElRef.current) {
      trackElRef.current.remove();
      trackElRef.current = null;
    }
    if (!textTrackUrl) {
      for (let i = 0; i < v.textTracks.length; i++) {
        v.textTracks[i]!.mode = 'disabled';
      }
      return;
    }
    const track = document.createElement('track');
    track.kind = 'subtitles';
    track.label = 'Subtitles';
    track.srclang = 'en';
    track.src = textTrackUrl;
    track.default = true;
    v.appendChild(track);
    trackElRef.current = track;
    track.addEventListener('load', () => {
      if (v.textTracks[0]) v.textTracks[0].mode = 'showing';
    });
    // Some browsers enable immediately
    setTimeout(() => {
      if (v.textTracks[0]) v.textTracks[0].mode = 'showing';
    }, 100);
  }, [textTrackUrl, url]);

  if (Platform.OS !== 'web') {
    return <View style={[styles.fill, style]} />;
  }

  return <View ref={hostRef} style={[styles.fill, style]} />;
}

const styles = StyleSheet.create({
  fill: { flex: 1, width: '100%', backgroundColor: '#000' },
});
