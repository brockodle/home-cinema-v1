/**
 * Single media focus — music XOR video. Starting one fully tears down the other
 * so dual expo-video Now Playing / FGS sessions never fight.
 */

import { endNowPlayingSession } from './nowPlaying';
import { clearLastVideoPlayerRoute } from './videoPlayerSession';

export const VIDEO_NP_CLIENT = 'rn:video';

type Listener = () => void;

const videoDismissListeners = new Set<Listener>();

/** Theater registers to unload + navigate away when music takes focus. */
export function subscribeVideoFocusDismiss(fn: Listener): () => void {
  videoDismissListeners.add(fn);
  return () => {
    videoDismissListeners.delete(fn);
  };
}

function notifyVideoDismiss(): void {
  for (const fn of [...videoDismissListeners]) {
    try {
      fn();
    } catch {
      /* ignore */
    }
  }
}

/** Call before music loadAndPlay — ends video NP, clears restore, dismisses theater. */
export function yieldVideoForMusic(): void {
  clearLastVideoPlayerRoute();
  void endNowPlayingSession(VIDEO_NP_CLIENT);
  notifyVideoDismiss();
}
