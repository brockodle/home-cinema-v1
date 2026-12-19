import React, { useEffect, useRef } from 'react';
import { Platform, View } from 'react-native';
import { useVideoPlayer, VideoView } from 'expo-video';
import { useMusicPlayback } from './useMusicPlayback';
import { musicPlaybackController } from './musicPlaybackController';

/**
 * Native audio sink for music (expo-video). Web uses HTMLAudioElement in the controller.
 *
 * One long-lived player — URI changes use replaceAsync (recreating via useVideoPlayer(source)
 * hard-kills after a few track changes). Now Playing is enabled only after a successful
 * replace+play so theater video does not fight a second MediaSession/FGS, and we never
 * toggle staysActiveInBackground off mid-load (that aborted playback).
 */
export function MusicAudioHost() {
  const np = useMusicPlayback();
  const progressTimer = useRef<ReturnType<typeof setInterval> | null>(null);
  const [url, setUrl] = React.useState<string | null>(null);
  const metaAtLoad = useRef<{
    title: string;
    artist: string;
    artwork?: string;
  } | null>(null);
  const seekGen = useRef(0);
  const durationSecRef = useRef(np.durationSec);
  durationSecRef.current = np.durationSec;
  const playingRef = useRef(np.playing);
  playingRef.current = np.playing;
  const replaceGen = useRef(0);
  /** True after replaceAsync finished for the current url — gates play()/NP. */
  const sourceReadyRef = useRef(false);

  const player = useVideoPlayer(null, (p) => {
    p.loop = false;
    p.staysActiveInBackground = true;
    p.showNowPlayingNotification = false;
  });

  useEffect(() => {
    if (Platform.OS === 'web') return;
    let cancelled = false;
    void (async () => {
      const u = await musicPlaybackController.currentPlayableUrl();
      if (cancelled) return;
      const track = musicPlaybackController.snapshot().track;
      metaAtLoad.current = track
        ? {
            title: track.title || 'Home Cinema',
            artist: track.artist ?? track.album ?? 'Music',
            artwork: track.posterUri ?? undefined,
          }
        : null;
      setUrl(u);
    })().catch((e) => {
      console.warn('[music] currentPlayableUrl failed', e);
    });
    return () => {
      cancelled = true;
    };
  }, [np.track?.path, np.index]);

  // Replace source on the same native player (do not recreate).
  useEffect(() => {
    if (Platform.OS === 'web') return;
    let cancelled = false;
    const gen = ++replaceGen.current;
    sourceReadyRef.current = false;
    void (async () => {
      if (!url) {
        try {
          player.pause();
          player.showNowPlayingNotification = false;
        } catch {
          /* ignore */
        }
        return;
      }
      const meta = metaAtLoad.current;
      const source = {
        uri: url,
        metadata: {
          title: meta?.title ?? 'Home Cinema',
          artist: meta?.artist ?? 'Music',
          artwork: meta?.artwork,
        },
      };
      musicPlaybackController.noteNativeReplaceQuietMs(2000);
      try {
        try {
          player.pause();
        } catch {
          /* ignore */
        }
        await player.replaceAsync(source);
        if (cancelled || gen !== replaceGen.current) return;
        sourceReadyRef.current = true;
        musicPlaybackController.noteNativeReplaceQuietMs(1500);
        // Keep background flag on — never flip it off around replace (kills audio).
        player.staysActiveInBackground = true;
        if (playingRef.current) {
          player.showNowPlayingNotification = true;
          player.play();
        } else {
          player.showNowPlayingNotification = false;
        }
      } catch (e) {
        console.warn('[music] replaceAsync failed', e);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [url, player]);

  useEffect(() => {
    if (Platform.OS === 'web') return;
    if (!url || !sourceReadyRef.current) return;
    try {
      player.staysActiveInBackground = true;
      if (np.playing) {
        player.showNowPlayingNotification = true;
        player.play();
      } else {
        player.pause();
        player.showNowPlayingNotification = false;
      }
    } catch {
      /* ignore */
    }
  }, [np.playing, url, player]);

  useEffect(() => {
    if (Platform.OS === 'web') return;
    const id = setInterval(() => {
      const gen = musicPlaybackController.nativeSeekGen();
      if (gen === seekGen.current) return;
      seekGen.current = gen;
      const seek = musicPlaybackController.consumeNativeSeekTarget();
      if (seek == null) return;
      try {
        player.currentTime = seek;
      } catch {
        /* ignore */
      }
    }, 200);
    return () => clearInterval(id);
  }, [player, url]);

  useEffect(() => {
    if (Platform.OS === 'web') return;
    if (progressTimer.current) {
      clearInterval(progressTimer.current);
      progressTimer.current = null;
    }
    if (!url) return;
    progressTimer.current = setInterval(() => {
      try {
        const pos = player.currentTime;
        const dur =
          player.duration > 0
            ? player.duration
            : durationSecRef.current > 0
              ? durationSecRef.current
              : 0;
        if (Number.isFinite(pos)) {
          musicPlaybackController.reportNativeProgress(pos, dur);
        }
      } catch {
        /* ignore */
      }
    }, 400);
    return () => {
      if (progressTimer.current) {
        clearInterval(progressTimer.current);
        progressTimer.current = null;
      }
    };
  }, [url, player]);

  useEffect(() => {
    if (Platform.OS === 'web') return;
    const sub = player.addListener('playToEnd', () => {
      void musicPlaybackController.notifyTrackEnded().catch((e) => {
        console.warn('[music] playToEnd skip failed', e);
      });
    });
    return () => sub.remove();
  }, [player]);

  if (Platform.OS === 'web') return null;

  return (
    <View style={{ width: 1, height: 1, opacity: 0, overflow: 'hidden' }}>
      <VideoView player={player} style={{ width: 1, height: 1 }} />
    </View>
  );
}
