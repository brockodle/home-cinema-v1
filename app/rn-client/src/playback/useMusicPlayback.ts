import { useEffect, useState } from 'react';
import {
  musicPlaybackController,
  type MusicPlaybackSnapshot,
} from './musicPlaybackController';

export function useMusicPlayback(): MusicPlaybackSnapshot & {
  togglePlayPause: () => void;
  stop: () => void;
  skipNext: () => Promise<void>;
  skipPrevious: () => Promise<void>;
  seekToFraction: (f: number) => void;
  playAt: (i: number) => void;
  cycleRepeat: () => void;
  toggleShuffle: () => void;
  playRows: (
    rows: Record<string, unknown>[],
    startIndex?: number
  ) => Promise<void>;
} {
  const [snap, setSnap] = useState(() => musicPlaybackController.snapshot());
  useEffect(() => {
    return musicPlaybackController.subscribe(() => {
      setSnap(musicPlaybackController.snapshot());
    });
  }, []);
  return {
    ...snap,
    togglePlayPause: () => musicPlaybackController.togglePlayPause(),
    stop: () => musicPlaybackController.stop(),
    skipNext: () => musicPlaybackController.skipNext(),
    skipPrevious: () => musicPlaybackController.skipPrevious(),
    seekToFraction: (f) => musicPlaybackController.seekToFraction(f),
    playAt: (i) => void musicPlaybackController.playAt(i),
    cycleRepeat: () => musicPlaybackController.cycleRepeat(),
    toggleShuffle: () => musicPlaybackController.toggleShuffle(),
    playRows: (rows, start) => musicPlaybackController.playRows(rows, start),
  };
}
