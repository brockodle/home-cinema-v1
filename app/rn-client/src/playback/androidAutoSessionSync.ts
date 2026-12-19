/**
 * Push music now-playing + queue into Android Auto MediaSession (native module).
 */

import { NativeModules, Platform } from 'react-native';
import type { MusicPlaybackSnapshot, MusicTrack } from './musicPlaybackController';

type HomeCinemaMediaNative = {
  updateSession: (json: string) => void;
  updateQueue: (json: string) => void;
};

function native(): HomeCinemaMediaNative | null {
  if (Platform.OS !== 'android') return null;
  const m = NativeModules.HomeCinemaMedia as HomeCinemaMediaNative | undefined;
  return m ?? null;
}

export function mediaIdForTrack(t: MusicTrack): string {
  return `track:${t.root}:${t.path}`;
}

let lastSessionKey = '';
let lastQueueKey = '';
let lastProgressAt = 0;

export function syncAndroidAutoQueue(queue: MusicTrack[]): void {
  const mod = native();
  if (!mod) return;
  const payload = queue.map((t, i) => ({
    mediaId: `q:${i}`,
    root: t.root,
    path: t.path,
    title: t.title,
    artist: t.artist ?? '',
    album: t.album ?? '',
    artworkUri: t.posterUri ?? '',
  }));
  const key = JSON.stringify(payload.map((p) => p.mediaId));
  if (key === lastQueueKey) return;
  lastQueueKey = key;
  try {
    mod.updateQueue(JSON.stringify(payload));
  } catch (e) {
    console.warn('[android-auto] updateQueue failed', e);
  }
}

export function syncAndroidAutoSession(
  snap: MusicPlaybackSnapshot,
  opts?: { force?: boolean }
): void {
  const mod = native();
  if (!mod) return;
  const track = snap.track;
  if (!track) {
    if (lastSessionKey === 'cleared') return;
    lastSessionKey = 'cleared';
    try {
      mod.updateSession(JSON.stringify({ cleared: true }));
    } catch {
      /* ignore */
    }
    return;
  }

  const durSec =
    snap.durationSec > 0
      ? snap.durationSec
      : track.durationSec && track.durationSec > 0
        ? track.durationSec
        : 0;
  const positionMs = Math.max(0, Math.round(snap.positionSec * 1000));
  const durationMs = durSec > 0 ? Math.round(durSec * 1000) : 0;
  const mediaId = mediaIdForTrack(track);

  const identityKey = `${mediaId}|${snap.playing}|${durationMs > 0 ? 1 : 0}`;
  const now = Date.now();
  const progressDue = now - lastProgressAt >= 900;
  if (!opts?.force && identityKey === lastSessionKey && !progressDue) {
    return;
  }
  if (identityKey !== lastSessionKey || opts?.force) {
    lastSessionKey = identityKey;
  }
  lastProgressAt = now;

  try {
    mod.updateSession(
      JSON.stringify({
        mediaId,
        title: track.title,
        artist: track.artist ?? track.album ?? 'Home Cinema',
        album: track.album ?? '',
        artworkUri: track.posterUri ?? '',
        playing: snap.playing,
        positionMs,
        durationMs,
      })
    );
  } catch (e) {
    console.warn('[android-auto] updateSession failed', e);
  }
}

/** Call from controller emit / progress paths. */
export function syncAndroidAutoFromSnapshot(snap: MusicPlaybackSnapshot): void {
  syncAndroidAutoQueue(snap.queue);
  syncAndroidAutoSession(snap);
}

/** Clear dedupe keys (e.g. on stop / queue replace) so the next sync always pushes. */
export function resetAndroidAutoSessionSync(): void {
  lastSessionKey = '';
  lastQueueKey = '';
  lastProgressAt = 0;
}
