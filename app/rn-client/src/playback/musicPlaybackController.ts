/**
 * Music playback controller — Flutter music_playback_controller / music_queue.
 * Uses HTMLAudioElement on web and expo-video player on native when available.
 */

import { getHomeCinemaClient } from '../api/homeCinemaClient';
import { resolvePlayableUrl } from './resolvePlayable';
import { putNowPlayingSession, endNowPlayingSession } from './nowPlaying';
import { resolvePosterUri } from '../catalog/catalogImages';
import {
  bindMediaSessionHandlers,
  clearMediaSession,
  setMediaSessionPlaybackState,
  setMediaSessionPositionState,
  updateMediaSessionMetadata,
} from './mediaSessionBridge';
import {
  resetAndroidAutoSessionSync,
  syncAndroidAutoQueue,
  syncAndroidAutoSession,
} from './androidAutoSessionSync';

export type MusicTrack = {
  path: string;
  root: number;
  title: string;
  artist?: string;
  album?: string;
  posterUri?: string | null;
  durationSec?: number | null;
  trackNumber?: number | null;
  /** Lowercase extension without dot, e.g. flac / mp3. */
  fileExtension?: string | null;
  /** Approximate kbps from file size + duration when known. */
  bitrateKbps?: number | null;
};

export type MusicPlaybackSnapshot = {
  queue: MusicTrack[];
  index: number;
  playing: boolean;
  positionSec: number;
  durationSec: number;
  track: MusicTrack | null;
  shuffle: boolean;
  repeat: 'off' | 'all' | 'one';
  /** Bumps when a native seek is requested (MusicAudioHost). */
  seekGeneration: number;
  /** True while load/play handshake is in flight (dock must ignore pointer). */
  loadInFlight: boolean;
  /** True after a successful play until stop() — gates mini-player mount. */
  sessionArmed: boolean;
};

type Listener = () => void;

const NP_CLIENT = 'rn:music';

function stampFileSizeBytes(stamp: unknown): number | null {
  if (typeof stamp !== 'string') return null;
  const m = /^s(\d+)$/i.exec(stamp.trim());
  if (!m) return null;
  const n = Number(m[1]);
  return Number.isFinite(n) && n > 0 ? n : null;
}

function extFromPath(path: string, fileExtension?: unknown): string | null {
  if (typeof fileExtension === 'string' && fileExtension.trim()) {
    return fileExtension.replace(/^\./, '').trim().toLowerCase();
  }
  const m = /\.([a-z0-9]{1,8})$/i.exec(path.replace(/\\/g, '/'));
  return m ? m[1]!.toLowerCase() : null;
}

function trackFromRow(row: Record<string, unknown>): MusicTrack {
  const path = String(row.path ?? '');
  const root =
    typeof row.root === 'number'
      ? row.root
      : Number(row.root) || 0;
  const title = String(
    row.title ?? row.fileName ?? path.split('/').pop() ?? 'Track'
  );
  const artist =
    typeof row.artist === 'string'
      ? row.artist
      : typeof row.pathArtist === 'string'
        ? row.pathArtist
        : undefined;
  const album =
    typeof row.album === 'string'
      ? row.album
      : typeof row.pathAlbum === 'string'
        ? row.pathAlbum
        : undefined;
  const durationSec =
    typeof row.durationSec === 'number' ? row.durationSec : null;
  const trackNumber =
    typeof row.trackNumber === 'number' && row.trackNumber > 0
      ? row.trackNumber
      : typeof row.track === 'number' && row.track > 0
        ? row.track
        : null;
  const fileExtension = extFromPath(path, row.fileExtension);
  let bitrateKbps: number | null = null;
  if (typeof row.bitrateKbps === 'number' && row.bitrateKbps > 0) {
    bitrateKbps = Math.round(row.bitrateKbps);
  } else if (typeof row.bitRate === 'number' && row.bitRate > 0) {
    bitrateKbps = Math.round(
      row.bitRate > 10000 ? row.bitRate / 1000 : row.bitRate
    );
  } else {
    const size = stampFileSizeBytes(row.contentStamp);
    if (size != null && durationSec != null && durationSec > 0.5) {
      bitrateKbps = Math.max(1, Math.round((size * 8) / durationSec / 1000));
    }
  }
  return {
    path,
    root,
    title,
    artist,
    album,
    posterUri: resolvePosterUri(row),
    durationSec,
    trackNumber,
    fileExtension,
    bitrateKbps,
  };
}

class MusicPlaybackControllerImpl {
  private queue: MusicTrack[] = [];
  private index = 0;
  private playing = false;
  private positionSec = 0;
  private durationSec = 0;
  private shuffle = false;
  private repeat: 'off' | 'all' | 'one' = 'off';
  private listeners = new Set<Listener>();
  private audio: HTMLAudioElement | null = null;
  private tickTimer: ReturnType<typeof setInterval> | null = null;
  private order: number[] = [];
  private mediaSessionReady = false;
  /** Ignore spurious `ended` right after a scrub / replace (FLAC/HTML5/ExoPlayer). */
  private ignoreEndedUntil = 0;
  private seekVerifyTimer: ReturnType<typeof setTimeout> | null = null;
  /** Native expo-video host consumes this after seekToFraction. */
  private pendingNativeSeekSec: number | null = null;
  /** Bumped on each native seek request — MusicAudioHost depends on this, not positionSec. */
  private nativeSeekGeneration = 0;
  /** Stale-abort token for overlapping loadAndPlay calls. */
  private loadGen = 0;
  /** True while a load/play handshake is in flight (blocks dock pause click-through). */
  private loadInFlight = false;
  /** Mini-player may mount only after a successful play until stop(). */
  private sessionArmed = false;
  /** Single-flight for skip / ended (ignore overlapping ends). */
  private skipInFlight: Promise<void> | null = null;
  /** Throttle snapshot emits from native progress (~1Hz). */
  private lastProgressEmitAt = 0;

  subscribe(fn: Listener): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  private emit() {
    for (const fn of this.listeners) fn();
  }

  private ensureMediaSession(): void {
    if (this.mediaSessionReady) return;
    this.mediaSessionReady = true;
    bindMediaSessionHandlers({
      play: () => {
        if (!this.playing) this.togglePlayPause();
      },
      pause: () => {
        if (this.playing) this.togglePlayPause();
      },
      previoustrack: () => {
        void this.skipPrevious().catch((e) => {
          console.warn('[music] prev failed', e);
        });
      },
      nexttrack: () => {
        void this.skipNext().catch((e) => {
          console.warn('[music] next failed', e);
        });
      },
      seekto: (timeSec) => {
        const dur = this.durationSec;
        if (dur > 0) this.seekToFraction(timeSec / dur);
      },
      seekbackward: () => {
        const dur = this.durationSec;
        if (dur > 0) {
          this.seekToFraction(Math.max(0, this.positionSec - 10) / dur);
        }
      },
      seekforward: () => {
        const dur = this.durationSec;
        if (dur > 0) {
          this.seekToFraction(Math.min(dur, this.positionSec + 10) / dur);
        }
      },
      stop: () => {
        this.stop();
      },
    });
  }

  private syncMediaSession(): void {
    this.ensureMediaSession();
    const track = this.queue[this.index];
    if (!track) {
      clearMediaSession();
      return;
    }
    updateMediaSessionMetadata({
      title: track.title,
      artist: track.artist,
      album: track.album,
      artworkUri: track.posterUri,
    });
    setMediaSessionPlaybackState(this.playing);
    if (typeof document !== 'undefined') {
      const label = [track.title, track.artist].filter(Boolean).join(' · ');
      document.title = label
        ? `${label} · Home Cinema`
        : 'Home Cinema';
    }
    const dur =
      this.durationSec > 0
        ? this.durationSec
        : track.durationSec && track.durationSec > 0
          ? track.durationSec
          : 0;
    if (dur > 0) {
      setMediaSessionPositionState({
        durationSec: dur,
        positionSec: this.positionSec,
      });
    }
  }

  snapshot(): MusicPlaybackSnapshot {
    return {
      queue: this.queue,
      index: this.index,
      playing: this.playing,
      positionSec: this.positionSec,
      durationSec: this.durationSec,
      track: this.queue[this.index] ?? null,
      shuffle: this.shuffle,
      repeat: this.repeat,
      seekGeneration: this.nativeSeekGeneration,
      loadInFlight: this.loadInFlight,
      sessionArmed: this.sessionArmed,
    };
  }

  private ensureAudio(): HTMLAudioElement | null {
    // Web: HTMLAudioElement. Native: MusicAudioHost + expo-video drives audio.
    if (typeof Audio === 'undefined') return null;
    if (!this.audio) {
      this.audio = new Audio();
      this.audio.preload = 'auto';
      this.audio.addEventListener('ended', () => {
        void this.onEnded();
      });
      this.audio.addEventListener('timeupdate', () => {
        if (!this.audio) return;
        this.positionSec = this.audio.currentTime;
        this.durationSec = Number.isFinite(this.audio.duration)
          ? this.audio.duration
          : this.durationSec;
        this.emit();
        if (this.playing) {
          setMediaSessionPlaybackState(true);
          if (this.durationSec > 0) {
            setMediaSessionPositionState({
              durationSec: this.durationSec,
              positionSec: this.positionSec,
            });
          }
        }
      });
      this.audio.addEventListener('loadedmetadata', () => {
        if (!this.audio) return;
        this.durationSec = Number.isFinite(this.audio.duration)
          ? this.audio.duration
          : 0;
        this.emit();
      });
      this.audio.addEventListener('error', () => {
        const err = this.audio?.error;
        console.warn(
          '[music] media error',
          err?.code,
          err?.message,
          this.audio?.src?.slice(0, 120)
        );
        this.playing = false;
        this.emit();
      });
    }
    return this.audio;
  }

  private rebuildOrder() {
    const n = this.queue.length;
    if (!this.shuffle || n === 0) {
      this.order = this.queue.map((_, i) => i);
      return;
    }
    // Keep current track first; shuffle the remainder (Flutter-style).
    const rest = this.queue
      .map((_, i) => i)
      .filter((i) => i !== this.index);
    for (let i = rest.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [rest[i], rest[j]] = [rest[j]!, rest[i]!];
    }
    this.order = [this.index, ...rest];
  }

  /** Index into `order` for the currently playing queue index. */
  private orderCursor(): number {
    if (!this.order.length) return 0;
    const at = this.order.indexOf(this.index);
    return at >= 0 ? at : 0;
  }

  private async playOrderOffset(delta: number): Promise<void> {
    if (!this.queue.length || !this.order.length) return;
    if (this.repeat === 'one' && delta !== 0) {
      // Repeat-one: next/prev restart the current track.
      await this.loadAndPlay(this.index);
      return;
    }
    const cur = this.orderCursor();
    let next = cur + delta;
    if (next < 0) {
      if (this.repeat === 'all') next = this.order.length - 1;
      else {
        this.seekToFraction(0);
        return;
      }
    } else if (next >= this.order.length) {
      if (this.repeat === 'all') next = 0;
      else {
        this.playing = false;
        this.emit();
        this.syncMediaSession();
        return;
      }
    }
    const qi = this.order[next];
    if (qi == null) return;
    await this.loadAndPlay(qi);
  }

  async playRows(
    rows: Record<string, unknown>[],
    startIndex = 0
  ): Promise<void> {
    const tracks = rows.map(trackFromRow).filter((t) => t.path);
    if (!tracks.length) return;
    // Exclusive media: kill theater before claiming audio / NP.
    // Dynamic import keeps vitest free of react-native SecureStore.
    const { yieldVideoForMusic } = await import('./mediaFocus');
    yieldVideoForMusic();
    this.queue = tracks;
    this.index = Math.max(0, Math.min(startIndex, tracks.length - 1));
    this.rebuildOrder();
    await this.loadAndPlay(this.index);
  }

  async playAlbum(
    artistName: string,
    albumName: string,
    rows: Record<string, unknown>[],
    startIndex = 0
  ): Promise<void> {
    await this.playRows(rows, startIndex);
  }

  async playArtist(
    artistName: string,
    rows: Record<string, unknown>[]
  ): Promise<void> {
    await this.playRows(rows, 0);
  }

  private async loadAndPlay(i: number): Promise<void> {
    const track = this.queue[i];
    if (!track) return;
    const gen = ++this.loadGen;
    // Quiet window so old playToEnd / ExoPlayer ended cannot race the new load.
    this.ignoreEndedUntil = Date.now() + 2500;
    this.index = i;
    this.positionSec = 0;
    this.durationSec =
      track.durationSec && track.durationSec > 0 ? track.durationSec : 0;
    // Disarm dock + clear playing before handshake. Leaving playing/sessionArmed
    // true from a prior track kept the mini-player clickable under the same
    // mouseup → ⏭/❚❚ → skip/pause aborting audio.play().
    // Do not audio.pause() here — that races the upcoming play().
    this.playing = false;
    this.sessionArmed = false;
    this.loadInFlight = true;
    this.emit();
    try {
      const { url } = await resolvePlayableUrl({
        root: track.root,
        path: track.path,
      });
      if (gen !== this.loadGen) return;
      const audio = this.ensureAudio();
      if (!audio) {
        // Native: MusicAudioHost + expo-video drives audio from snapshot.
        this.playing = true;
        this.sessionArmed = true;
        this.ignoreEndedUntil = Date.now() + 2000;
        this.emit();
        this.syncMediaSession();
        this.startTick();
        this.pushNowPlayingSession();
        return;
      }
      try {
        // Do not pause() here — a pause mid-handshake races audio.play() and
        // surfaces as "play() was interrupted by a call to pause()" on web.
        // Assigning src aborts any prior playback cleanly.
        audio.src = url;
      } catch {
        /* ignore */
      }
      // Cap wait: a wedged SFTP/file stream used to hang play() forever so the
      // dock never armed (network only showed the video NP DELETE).
      const playWithTimeout = (ms: number) =>
        Promise.race([
          audio.play(),
          new Promise<never>((_, reject) => {
            setTimeout(() => reject(new Error(`play_timeout_${ms}ms`)), ms);
          }),
        ]);
      try {
        await playWithTimeout(12_000);
        if (gen !== this.loadGen) return;
        this.playing = true;
        this.sessionArmed = true;
      } catch (e) {
        if (gen !== this.loadGen) return;
        // Retry after a beat — dock click-through / autoplay races often clear.
        try {
          await new Promise((r) => setTimeout(r, 120));
          if (gen !== this.loadGen) return;
          await playWithTimeout(8_000);
          this.playing = true;
          this.sessionArmed = true;
        } catch (e2) {
          this.playing = false;
          const msg = e2 instanceof Error ? e2.message : String(e2);
          console.warn('[music] play failed', msg.slice(0, 160));
        }
      }
      if (gen !== this.loadGen) return;
      this.emit();
      this.syncMediaSession();
      this.pushNowPlayingSession();
      this.startTick();
    } catch (e) {
      if (gen !== this.loadGen) return;
      this.playing = false;
      const msg = e instanceof Error ? e.message : String(e);
      console.warn('[music] loadAndPlay failed', msg.slice(0, 160));
      this.emit();
      this.syncMediaSession();
    } finally {
      if (gen === this.loadGen) {
        this.loadInFlight = false;
        this.emit();
      }
    }
  }

  private pushNowPlayingSession() {
    const t = this.queue[this.index];
    if (!t) return;
    void putNowPlayingSession({
      path: t.path,
      root: t.root,
      clientId: NP_CLIENT,
      // Keep the session alive while paused; only `paused` flips transport.
      playing: true,
      paused: !this.playing,
      positionSec: this.positionSec,
      durationSec: this.durationSec || undefined,
      contentType: 'music',
      title: t.title,
      subtitle: [t.artist, t.album].filter(Boolean).join(' · ') || t.artist,
      posterUrl: t.posterUri ?? undefined,
    });
  }

  private startTick() {
    if (this.tickTimer) return;
    this.tickTimer = setInterval(() => {
      if (!this.queue[this.index]) return;
      // Heartbeat while paused too — otherwise the server extrapolates playhead.
      this.pushNowPlayingSession();
    }, 4000);
  }

  private async onEnded() {
    if (Date.now() < this.ignoreEndedUntil) {
      return;
    }
    // ExoPlayer often fires ended at t≈0 right after replaceAsync — ignore those.
    if (this.positionSec < 2) {
      return;
    }
    if (this.durationSec > 0 && this.positionSec < this.durationSec - 1.25) {
      return;
    }
    if (this.skipInFlight) return;
    this.skipInFlight = (async () => {
      if (this.repeat === 'one') {
        await this.loadAndPlay(this.index);
        return;
      }
      await this.playOrderOffset(1);
    })().finally(() => {
      this.skipInFlight = null;
    });
    await this.skipInFlight;
  }

  /** Native host: playToEnd / ExoPlayer ended — shared quiet-window + single-flight. */
  async notifyTrackEnded(): Promise<void> {
    await this.onEnded();
  }

  /** Native host: bump quiet window after replaceAsync (spurious ended). */
  noteNativeReplaceQuietMs(ms: number) {
    const until = Date.now() + Math.max(0, ms);
    if (until > this.ignoreEndedUntil) this.ignoreEndedUntil = until;
  }

  togglePlayPause() {
    if (!this.queue[this.index]) return;
    // Dock click-through during any load — ignore (playing may still look true
    // briefly on older snapshots; loadInFlight alone is the source of truth).
    if (this.loadInFlight) return;
    const audio = this.ensureAudio();
    if (!audio) {
      this.playing = !this.playing;
      this.emit();
      this.syncMediaSession();
      this.pushNowPlayingSession();
      if (this.playing) this.startTick();
      return;
    }
    if (this.playing) {
      audio.pause();
      this.playing = false;
      this.emit();
      this.syncMediaSession();
      this.pushNowPlayingSession();
      return;
    }
    void audio
      .play()
      .then(() => {
        this.playing = true;
        this.sessionArmed = true;
        this.emit();
        this.syncMediaSession();
        this.pushNowPlayingSession();
        this.startTick();
      })
      .catch((e) => {
        this.playing = false;
        const msg = e instanceof Error ? e.message : String(e);
        console.warn('[music] resume failed', msg.slice(0, 160));
        this.emit();
        this.syncMediaSession();
        this.pushNowPlayingSession();
      });
  }

  /** Pause without clearing the queue (theater / Auto focus). */
  pauseForFocus() {
    if (!this.queue[this.index] || !this.playing) return;
    const audio = this.ensureAudio();
    if (audio) audio.pause();
    this.playing = false;
    this.emit();
    this.syncMediaSession();
    this.pushNowPlayingSession();
  }

  async skipNext() {
    // Dock ⏭ click-through during load advances the queue and aborts play().
    if (this.loadInFlight) return;
    if (this.skipInFlight) return;
    this.skipInFlight = (async () => {
      try {
        await this.playOrderOffset(1);
      } catch (e) {
        console.warn('[music] skipNext failed', e);
      }
    })().finally(() => {
      this.skipInFlight = null;
    });
    await this.skipInFlight;
  }

  async skipPrevious() {
    if (this.loadInFlight) return;
    if (this.skipInFlight) return;
    this.skipInFlight = (async () => {
      try {
        if (!this.queue.length) return;
        // Standard player UX: restart current if >3s in, else previous in order.
        if (this.positionSec > 3) {
          this.seekToFraction(0);
          return;
        }
        await this.playOrderOffset(-1);
      } catch (e) {
        console.warn('[music] skipPrevious failed', e);
      }
    })().finally(() => {
      this.skipInFlight = null;
    });
    await this.skipInFlight;
  }

  private resolveDurationSec(audio: HTMLAudioElement | null): number {
    const track = this.queue[this.index];
    if (this.durationSec > 0 && Number.isFinite(this.durationSec)) {
      return this.durationSec;
    }
    if (audio && Number.isFinite(audio.duration) && audio.duration > 0) {
      return audio.duration;
    }
    if (track?.durationSec != null && track.durationSec > 0) {
      return track.durationSec;
    }
    return 0;
  }

  /**
   * Seek via HTMLAudioElement.currentTime when Range/seekable works (MP3/FLAC/M4A).
   * If the browser refuses (common before seekable is ready, or some FLAC streams),
   * reopen with a media-fragment `#t=` so playback resumes at the scrub point.
   */
  seekToFraction(f: number) {
    const audio = this.ensureAudio();
    const dur = this.resolveDurationSec(audio);
    if (!(dur > 0)) return;
    const clamped = Math.max(0, Math.min(1, f));
    // Keep a tiny epsilon off EOF so scrubbing near the end does not fire `ended`
    // and advance the queue (looked like “timeline skips the track”).
    const target = Math.min(clamped * dur, Math.max(0, dur - 0.35));
    this.ignoreEndedUntil = Date.now() + 1200;
    if (!(this.durationSec > 0)) this.durationSec = dur;
    this.positionSec = target;
    this.emit();
    this.syncMediaSession();

    if (!audio) {
      this.pendingNativeSeekSec = target;
      this.nativeSeekGeneration += 1;
      this.emit();
      return;
    }

    const applyCurrentTime = () => {
      try {
        const anyAudio = audio as HTMLAudioElement & {
          fastSeek?: (t: number) => void;
        };
        if (typeof anyAudio.fastSeek === 'function') {
          anyAudio.fastSeek(target);
        } else {
          audio.currentTime = target;
        }
      } catch (e) {
        console.warn('[music] seek failed', e);
        void this.seekViaMediaFragment(target);
        return;
      }
    };

    applyCurrentTime();

    if (this.seekVerifyTimer) clearTimeout(this.seekVerifyTimer);
    this.seekVerifyTimer = setTimeout(() => {
      this.seekVerifyTimer = null;
      if (!this.audio || this.audio !== audio) return;
      const drifted = Math.abs(audio.currentTime - target) > 1.25;
      if (drifted) {
        void this.seekViaMediaFragment(target);
      } else {
        this.positionSec = audio.currentTime;
        this.emit();
        this.syncMediaSession();
      }
    }, 280);
  }

  /** Reopen the same file at `targetSec` using Media Fragments (`#t=`). */
  private async seekViaMediaFragment(targetSec: number): Promise<void> {
    const track = this.queue[this.index];
    const audio = this.ensureAudio();
    if (!track || !audio) return;
    this.ignoreEndedUntil = Date.now() + 1500;
    try {
      const { url } = await resolvePlayableUrl({
        root: track.root,
        path: track.path,
      });
      const base = url.split('#')[0] ?? url;
      const t = Math.max(0, targetSec);
      audio.src = `${base}#t=${t.toFixed(3)}`;
      this.positionSec = t;
      await audio.play();
      this.playing = true;
      this.emit();
      this.syncMediaSession();
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      console.warn('[music] fragment seek failed', msg.slice(0, 160));
      this.playing = false;
      this.emit();
    }
  }

  setVolume(v: number) {
    const audio = this.ensureAudio();
    if (audio) audio.volume = Math.max(0, Math.min(1, v));
  }

  toggleShuffle() {
    this.shuffle = !this.shuffle;
    this.rebuildOrder();
    this.emit();
  }

  cycleRepeat() {
    this.repeat =
      this.repeat === 'off' ? 'all' : this.repeat === 'all' ? 'one' : 'off';
    this.emit();
  }

  async playAt(index: number) {
    if (index < 0 || index >= this.queue.length) return;
    await this.loadAndPlay(index);
  }

  stop() {
    // Same click that started playAlbum can land on the new dock ✕ — ignore
    // until the load handshake finishes (otherwise pause() aborts play()).
    if (this.loadInFlight) return;
    const audio = this.ensureAudio();
    if (audio) {
      audio.pause();
      audio.removeAttribute('src');
    }
    this.playing = false;
    this.sessionArmed = false;
    this.queue = [];
    this.index = 0;
    if (this.tickTimer) {
      clearInterval(this.tickTimer);
      this.tickTimer = null;
    }
    clearMediaSession();
    this.mediaSessionReady = false;
    void endNowPlayingSession(NP_CLIENT);
    this.emit();
  }

  /** Native bridge: current HTTP file URL for expo-video host. */
  async currentPlayableUrl(): Promise<string | null> {
    const t = this.queue[this.index];
    if (!t) return null;
    const r = await resolvePlayableUrl({ root: t.root, path: t.path });
    return r.url;
  }

  /** Native host: take pending seek target (seconds), or null. */
  consumeNativeSeekTarget(): number | null {
    const t = this.pendingNativeSeekSec;
    this.pendingNativeSeekSec = null;
    return t;
  }

  /** Generation counter so MusicAudioHost can seek without depending on positionSec. */
  nativeSeekGen(): number {
    return this.nativeSeekGeneration;
  }

  /** Play a track from Auto mediaId (`track:root:path` or `q:index`). */
  async playMediaId(mediaId: string): Promise<void> {
    const id = mediaId.trim();
    if (!id) return;
    if (id.startsWith('q:')) {
      const idx = Number(id.slice(2));
      if (Number.isFinite(idx)) await this.playAt(Math.floor(idx));
      return;
    }
    if (id.startsWith('track:')) {
      const rest = id.slice('track:'.length);
      const colon = rest.indexOf(':');
      if (colon > 0) {
        const root = Number(rest.slice(0, colon)) || 0;
        const path = rest.slice(colon + 1);
        const qi = this.queue.findIndex((t) => t.path === path && t.root === root);
        if (qi >= 0) {
          await this.playAt(qi);
          return;
        }
        await this.playRows([{ path, root, title: path.split('/').pop() ?? 'Track' }], 0);
        return;
      }
    }
  }

  /** Native host: mirror expo-video clock into the snapshot. */
  reportNativeProgress(positionSec: number, durationSec: number) {
    if (Number.isFinite(positionSec) && positionSec >= 0) {
      this.positionSec = positionSec;
    }
    if (Number.isFinite(durationSec) && durationSec > 0) {
      this.durationSec = durationSec;
    }
    const now = Date.now();
    // ~1Hz emits — dock/Auto updateSession storms were amplifying FGS races.
    if (now - this.lastProgressEmitAt < 1000) return;
    this.lastProgressEmitAt = now;
    this.emit();
  }

  /** True when music owns a queue track (blocks theater restore / dual NP). */
  hasActiveTrack(): boolean {
    return this.queue[this.index] != null;
  }

  /** @internal vitest — seed a queue without network. */
  seedQueueForTest(tracks: MusicTrack[], index = 0) {
    this.queue = tracks;
    this.index = Math.max(0, Math.min(index, Math.max(0, tracks.length - 1)));
    this.playing = false;
    this.positionSec = 0;
    this.durationSec = tracks[this.index]?.durationSec ?? 0;
    this.lastProgressEmitAt = 0;
    this.rebuildOrder();
    this.emit();
  }

  /** @internal vitest — inspect load generation. */
  loadGenForTest(): number {
    return this.loadGen;
  }

  /** @internal vitest — force quiet window. */
  setIgnoreEndedUntilForTest(untilMs: number) {
    this.ignoreEndedUntil = untilMs;
  }

  /** @internal vitest — simulate in-flight load for click-through guard. */
  setLoadInFlightForTest(v: boolean) {
    this.loadInFlight = v;
  }
}

export const musicPlaybackController = new MusicPlaybackControllerImpl();

export function buildAlbumQueue(
  rows: Record<string, unknown>[]
): MusicTrack[] {
  return rows.map(trackFromRow).filter((t) => t.path);
}

/** Prefer web Audio; expose helper to resolve library file for native VideoPlayer. */
export function libraryFilePlaybackUrl(path: string, root = 0): string {
  return getHomeCinemaClient().libraryFileUrl({ path, root });
}
