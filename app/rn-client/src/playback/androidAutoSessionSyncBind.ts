/**
 * Subscribe musicPlaybackController → Android Auto MediaSession sync.
 */

import { Platform } from 'react-native';
import { musicPlaybackController } from './musicPlaybackController';
import { syncAndroidAutoFromSnapshot } from './androidAutoSessionSync';

let bound = false;

export function bindAndroidAutoSessionSync(): () => void {
  if (Platform.OS !== 'android' || bound) return () => undefined;
  bound = true;
  const unsub = musicPlaybackController.subscribe(() => {
    syncAndroidAutoFromSnapshot(musicPlaybackController.snapshot());
  });
  // Initial push if something is already playing.
  syncAndroidAutoFromSnapshot(musicPlaybackController.snapshot());
  return () => {
    bound = false;
    unsub();
  };
}
