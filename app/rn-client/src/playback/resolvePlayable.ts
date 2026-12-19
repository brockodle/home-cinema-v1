import { getHomeCinemaClient } from '../api/homeCinemaClient';
import {
  isAudioLibraryPath,
  isBrowserNativeVideoPath,
} from '../catalog/continueWatching';
import { loadDataSaver, remuxMaxHeightForRemote } from './dataSaver';

export type PlaybackEngineKind =
  | 'direct-http'
  | 'direct-smb'
  | 'html5-remux'
  | 'expo-video';

export type PlaybackMode = 'direct' | 'remux' | 'auto';

export type ResolvePlayableOpts = {
  root?: number;
  path: string;
  mode?: PlaybackMode;
  startSec?: number;
  audioIndex?: number;
  subtitleIndex?: number | null;
};

/**
 * Auto mode: remux containers expo-video / HTML5 cannot decode reliably
 * (MKV + DTS/AC3). Native Android previously used direct and stayed silent.
 */
export function resolveAutoPlaybackMode(path: string): 'direct' | 'remux' {
  if (isAudioLibraryPath(path)) return 'direct';
  if (!isBrowserNativeVideoPath(path)) return 'remux';
  return 'direct';
}

/**
 * Resolve a playable URL.
 *
 * Flutter desktop uses libVLC for true direct MKV (with DTS/AC3 audio).
 * RN (web + native) remuxes non-browser-native containers → AAC.
 * Live remux supports `startSec` reopen for scrub.
 *
 * Music: server remux is video-only — always stream `/api/library/file` for audio.
 */
export async function resolvePlayableUrl(
  opts: ResolvePlayableOpts
): Promise<{ url: string; kind: PlaybackEngineKind; label: string }> {
  const client = getHomeCinemaClient();

  // Audio tracks must never hit remux=1 (server returns remux_video_only JSON).
  if (isAudioLibraryPath(opts.path)) {
    return {
      url: client.libraryFileUrl({ root: opts.root, path: opts.path }),
      kind: 'direct-http',
      label: 'Direct · Audio',
    };
  }

  let mode = opts.mode ?? 'auto';

  if (mode === 'auto') {
    mode = resolveAutoPlaybackMode(opts.path);
  }

  if (mode === 'remux') {
    await loadDataSaver();
    const maxHeight = remuxMaxHeightForRemote();
    // Prefer warm spool when available (Range-seekable) over live pipe on cellular.
    void client
      .libraryRemuxWarm({
        root: opts.root,
        path: opts.path,
        startSec: opts.startSec,
      })
      .catch(() => undefined);
    const label =
      maxHeight != null
        ? `Remux · ≤${maxHeight}p`
        : 'Remux · AAC';
    return {
      url: client.libraryFileUrl({
        root: opts.root,
        path: opts.path,
        remux: true,
        cast: false,
        startSec: opts.startSec,
        audioIndex: opts.audioIndex,
        subtitleIndex: opts.subtitleIndex,
        maxHeight,
      }),
      kind: 'html5-remux',
      label,
    };
  }

  try {
    const direct = await client.libraryDirectUrl(opts);
    const smb =
      (typeof direct.directPlayUrl === 'string' && direct.directPlayUrl) ||
      (typeof direct.smbDirectPlayUrl === 'string' &&
        direct.smbDirectPlayUrl) ||
      (typeof direct.url === 'string' && direct.url) ||
      (typeof direct.directUrl === 'string' && direct.directUrl) ||
      '';
    if (smb && !/^https?:\/\//i.test(smb)) {
      return {
        url: client.libraryFileUrl({ root: opts.root, path: opts.path }),
        kind: 'direct-http',
        label: 'Direct · HTTP',
      };
    }
    if (smb) {
      return { url: smb, kind: 'direct-smb', label: 'Direct · SMB' };
    }
  } catch {
    /* fall through */
  }

  return {
    url: client.libraryFileUrl({ root: opts.root, path: opts.path }),
    kind: 'direct-http',
    label: 'Direct · HTTP',
  };
}

export async function upsertVideoProgress(opts: {
  path: string;
  root?: number;
  positionSec: number;
  durationSec?: number | null;
  paused?: boolean;
  completed?: boolean;
  clientId?: string;
  title?: string;
}): Promise<void> {
  try {
    const client = getHomeCinemaClient();
    const dur = opts.durationSec ?? null;
    const ratio =
      dur != null && dur > 0 ? opts.positionSec / dur : 0;
    const completed =
      opts.completed === true || (Number.isFinite(ratio) && ratio >= 0.92);
    await client.libraryPlaybackProgressPut({
      path: opts.path,
      root: opts.root ?? 0,
      positionSec: opts.positionSec,
      durationSec: dur,
      paused: opts.paused ?? false,
      playing: !(opts.paused ?? false),
      completed: completed || undefined,
      clientId: opts.clientId ?? 'rn:desktop',
      deviceName: 'Home Cinema RN',
      title: opts.title,
    });
  } catch {
    /* progress keepalive — ignore timeouts / offline */
  }
}
