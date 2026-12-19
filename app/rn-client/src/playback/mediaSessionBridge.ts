/**
 * Browser Media Session API — OS / Bluetooth / Cast transport metadata.
 * Web-only; no-ops on native.
 */

export type MediaSessionTrackInfo = {
  title: string;
  artist?: string;
  album?: string;
  artworkUri?: string | null;
};

function mediaSession(): MediaSession | null {
  if (typeof navigator === 'undefined') return null;
  const ms = (navigator as Navigator & { mediaSession?: MediaSession })
    .mediaSession;
  return ms ?? null;
}

function artworkEntries(uri: string | null | undefined): MediaImage[] {
  if (!uri) return [];
  return [
    { src: uri, sizes: '96x96', type: 'image/jpeg' },
    { src: uri, sizes: '256x256', type: 'image/jpeg' },
    { src: uri, sizes: '512x512', type: 'image/jpeg' },
  ];
}

export function updateMediaSessionMetadata(info: MediaSessionTrackInfo): void {
  const ms = mediaSession();
  if (!ms || typeof MediaMetadata === 'undefined') return;
  try {
    ms.metadata = new MediaMetadata({
      title: info.title || 'Home Cinema',
      artist: info.artist || 'Home Cinema',
      album: info.album || '',
      artwork: artworkEntries(info.artworkUri),
    });
  } catch (e) {
    console.warn('[mediaSession] metadata failed', e);
  }
}

export function setMediaSessionPlaybackState(
  playing: boolean
): void {
  const ms = mediaSession();
  if (!ms) return;
  try {
    ms.playbackState = playing ? 'playing' : 'paused';
  } catch {
    /* unsupported */
  }
}

export function setMediaSessionPositionState(opts: {
  durationSec: number;
  positionSec: number;
  playbackRate?: number;
}): void {
  const ms = mediaSession();
  if (!ms || typeof ms.setPositionState !== 'function') return;
  const duration = Math.max(0, opts.durationSec);
  const position = Math.max(
    0,
    Math.min(duration || opts.positionSec, opts.positionSec)
  );
  if (!(duration > 0) || !Number.isFinite(position)) return;
  try {
    ms.setPositionState({
      duration,
      position,
      playbackRate: opts.playbackRate ?? 1,
    });
  } catch {
    /* Chromium throws if position > duration briefly */
  }
}

export type MediaSessionHandlers = {
  play?: () => void;
  pause?: () => void;
  previoustrack?: () => void;
  nexttrack?: () => void;
  seekto?: (timeSec: number) => void;
  seekbackward?: () => void;
  seekforward?: () => void;
  stop?: () => void;
};

let handlersBound = false;

export function bindMediaSessionHandlers(handlers: MediaSessionHandlers): void {
  const ms = mediaSession();
  if (!ms) return;
  const set = (action: MediaSessionAction, fn: MediaSessionActionHandler | null) => {
    try {
      ms.setActionHandler(action, fn);
    } catch {
      /* action unsupported on this browser */
    }
  };

  set('play', handlers.play ? () => handlers.play!() : null);
  set('pause', handlers.pause ? () => handlers.pause!() : null);
  set('previoustrack', handlers.previoustrack ? () => handlers.previoustrack!() : null);
  set('nexttrack', handlers.nexttrack ? () => handlers.nexttrack!() : null);
  set('stop', handlers.stop ? () => handlers.stop!() : null);
  set(
    'seekto',
    handlers.seekto
      ? (details) => {
          if (details.seekTime != null) handlers.seekto!(details.seekTime);
        }
      : null
  );
  set(
    'seekbackward',
    handlers.seekbackward ? () => handlers.seekbackward!() : null
  );
  set(
    'seekforward',
    handlers.seekforward ? () => handlers.seekforward!() : null
  );
  handlersBound = true;
}

export function clearMediaSession(): void {
  const ms = mediaSession();
  if (!ms) return;
  try {
    ms.metadata = null;
    ms.playbackState = 'none';
  } catch {
    /* ignore */
  }
  if (!handlersBound) return;
  for (const action of [
    'play',
    'pause',
    'previoustrack',
    'nexttrack',
    'seekto',
    'seekbackward',
    'seekforward',
    'stop',
  ] as MediaSessionAction[]) {
    try {
      ms.setActionHandler(action, null);
    } catch {
      /* ignore */
    }
  }
  handlersBound = false;
}
