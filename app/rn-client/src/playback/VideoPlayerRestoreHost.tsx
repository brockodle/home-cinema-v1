import React, { useEffect, useRef } from 'react';
import { AppState, Platform } from 'react-native';
import { usePathname, useRouter } from 'expo-router';
import {
  getLastVideoPlayerRoute,
  hydrateLastVideoPlayerRoute,
} from './videoPlayerSession';
import { musicPlaybackController } from './musicPlaybackController';

/**
 * When returning from background, reopen theater if a session is still recorded
 * (shade notification / process death while playing).
 * Skip restore while music owns a track — dual expo-video NP / FGS fights kill the process.
 */
export function VideoPlayerRestoreHost() {
  const router = useRouter();
  const pathname = usePathname();
  const pathnameRef = useRef(pathname);
  pathnameRef.current = pathname;
  const wasBackground = useRef(false);

  useEffect(() => {
    if (Platform.OS === 'web') return;
    void hydrateLastVideoPlayerRoute();
  }, []);

  useEffect(() => {
    if (Platform.OS === 'web') return;
    const sub = AppState.addEventListener('change', (next) => {
      if (next === 'background' || next === 'inactive') {
        wasBackground.current = true;
        return;
      }
      if (next !== 'active' || !wasBackground.current) return;
      wasBackground.current = false;
      if (pathnameRef.current?.includes('/player')) return;
      if (musicPlaybackController.hasActiveTrack()) return;
      const last = getLastVideoPlayerRoute();
      if (!last?.path) return;
      router.push({
        pathname: '/player/[path]',
        params: { path: last.path, root: String(last.root) },
      });
    });
    return () => sub.remove();
  }, [router]);

  return null;
}
