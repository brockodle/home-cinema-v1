import { Image } from 'expo-image';
import { Platform } from 'react-native';
import { getHomeCinemaClient } from '../api/homeCinemaClient';
import { ApiRequestQueue } from '../api/apiRequestQueue';
import { isBrowserNativeVideoPath } from '../catalog/continueWatching';
import { InteractionPauseController } from '../catalog/interactionPauseController';
import { LibraryUserPriorityGate } from '../catalog/libraryUserPriorityGate';
import { LibraryUiScheduler } from '../catalog/libraryUiScheduler';

export type RemuxWarmTarget = {
  root: number;
  path: string;
  /** Optional landscape/poster URI to prefetch into the image cache. */
  thumbUri?: string | null;
};

/**
 * Browser playback warm-up after the shell is idle.
 *
 * Uses POST `/api/library/remux/warm` (JSON, returns immediately) instead of
 * fetching the video URL with Range — cast spool can take minutes and reverse
 * proxies then surface failures that Chrome labels as CORS.
 *
 * Also prefetches thumb URIs into expo-image's cache.
 */
export function warmBrowserPlaybackAssets(
  targets: RemuxWarmTarget[],
  opts?: { maxRemux?: number }
): () => void {
  let cancelled = false;
  const maxRemux = opts?.maxRemux ?? 3;

  const thumbs = targets
    .map((t) => t.thumbUri)
    .filter((u): u is string => !!u && /^https?:\/\//i.test(u))
    .slice(0, 24);

  const remuxTargets =
    Platform.OS === 'web'
      ? targets
          .filter((t) => t.path && !isBrowserNativeVideoPath(t.path))
          .slice(0, maxRemux)
      : [];

  const cancelIdle = LibraryUiScheduler.afterPaintThenIdle(() => {
    LibraryUserPriorityGate.whenIdle(() => {
      if (cancelled) return;
      if (thumbs.length) {
        void Image.prefetch(thumbs).catch(() => undefined);
      }
      if (!remuxTargets.length) return;
      void spoolRemux(remuxTargets, () => cancelled);
    });
  });

  return () => {
    cancelled = true;
    cancelIdle();
  };
}

async function spoolRemux(
  targets: RemuxWarmTarget[],
  isCancelled: () => boolean
): Promise<void> {
  const client = getHomeCinemaClient();
  // Do not gate on /api/health — remux load can starve that probe and would
  // skip warming entirely when it is most useful.

  for (const t of targets) {
    if (isCancelled()) return;
    while (
      !isCancelled() &&
      (!LibraryUserPriorityGate.canRunHeavyBackgroundWork ||
        ApiRequestQueue.isPlaybackActive)
    ) {
      await sleep(500);
    }
    if (isCancelled()) return;
    if (InteractionPauseController.isPaused) {
      await sleep(500);
      continue;
    }

    try {
      await client.libraryRemuxWarm({ root: t.root, path: t.path });
    } catch {
      /* offline / older server without warm endpoint */
    }
  }
}

function sleep(ms: number): Promise<void> {
  return new Promise((r) => setTimeout(r, ms));
}
