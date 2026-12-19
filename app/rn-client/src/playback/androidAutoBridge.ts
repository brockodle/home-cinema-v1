/**
 * Android Auto deep-link + native command bridge.
 */

import * as Linking from 'expo-linking';
import { DeviceEventEmitter, NativeEventEmitter, NativeModules, Platform } from 'react-native';
import { musicPlaybackController } from './musicPlaybackController';
import { bindAndroidAutoSessionSync } from './androidAutoSessionSyncBind';
import {
  pushAndroidAutoRecentTrack,
  syncAndroidAutoBrowseTree,
} from './androidAutoLibrarySync';
import { getHomeCinemaClient } from '../api/homeCinemaClient';

let subscribed = false;

type MediaCommand = {
  command?: string;
  id?: string;
  path?: string;
  root?: string;
  sec?: string;
  q?: string;
};

async function handleCommand(cmd: MediaCommand): Promise<void> {
  const command = String(cmd.command ?? '').trim();
  if (!command) return;
  try {
    switch (command) {
      case 'play': {
        const snap = musicPlaybackController.snapshot();
        if (!snap.playing) musicPlaybackController.togglePlayPause();
        break;
      }
      case 'pause': {
        const snap = musicPlaybackController.snapshot();
        if (snap.playing) musicPlaybackController.pauseForFocus();
        break;
      }
      case 'next':
        await musicPlaybackController.skipNext();
        break;
      case 'prev':
        await musicPlaybackController.skipPrevious();
        break;
      case 'stop':
        musicPlaybackController.stop();
        break;
      case 'seek': {
        const sec = Number(cmd.sec ?? '');
        const snap = musicPlaybackController.snapshot();
        const dur = snap.durationSec;
        if (Number.isFinite(sec) && dur > 0) {
          musicPlaybackController.seekToFraction(
            Math.max(0, Math.min(1, sec / dur))
          );
        }
        break;
      }
      case 'play-id': {
        const id = cmd.id;
        if (id) await musicPlaybackController.playMediaId(decodeURIComponent(id));
        break;
      }
      case 'play-track': {
        const trackPath = cmd.path;
        const root = cmd.root != null ? Number(cmd.root) || 0 : 0;
        if (trackPath) {
          await musicPlaybackController.playRows(
            [
              {
                path: decodeURIComponent(trackPath),
                root,
                title: 'Track',
              },
            ],
            0
          );
        }
        break;
      }
      case 'search': {
        const q = (cmd.q ?? '').trim();
        if (!q) break;
        try {
          const page = await getHomeCinemaClient().libraryCatalogPage({
            category: 'music',
            offset: 0,
            limit: 40,
          });
          const items = Array.isArray(page.items)
            ? (page.items as Record<string, unknown>[])
            : [];
          const needle = q.toLowerCase();
          const hit = items.find((it) => {
            const title = String(it.title ?? it.path ?? '').toLowerCase();
            const artist = String(it.pathArtist ?? it.artist ?? '').toLowerCase();
            return title.includes(needle) || artist.includes(needle);
          });
          if (hit && typeof hit.path === 'string') {
            await musicPlaybackController.playRows(
              [
                {
                  path: hit.path,
                  root: typeof hit.root === 'number' ? hit.root : 0,
                  title: String(hit.title ?? hit.path),
                  artist:
                    typeof hit.pathArtist === 'string'
                      ? hit.pathArtist
                      : undefined,
                },
              ],
              0
            );
          }
        } catch (e) {
          console.warn('[android-auto] search failed', e);
        }
        break;
      }
      default:
        break;
    }
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    console.warn('[android-auto] command failed', msg.slice(0, 160));
  }
}

async function handleUrl(url: string): Promise<void> {
  if (!url.includes('auto/')) return;
  let parsed: URL;
  try {
    parsed = new URL(url.replace('homecinema://', 'https://hc.local/'));
  } catch {
    return;
  }
  const path = parsed.pathname.replace(/^\//, '');
  const parts = path.split('/');
  const autoIdx = parts.indexOf('auto');
  const command = autoIdx >= 0 ? parts[autoIdx + 1] ?? '' : '';
  await handleCommand({
    command,
    id: parsed.searchParams.get('id') ?? undefined,
    path: parsed.searchParams.get('path') ?? undefined,
    root: parsed.searchParams.get('root') ?? undefined,
    sec: parsed.searchParams.get('sec') ?? undefined,
    q: parsed.searchParams.get('q') ?? undefined,
  });
}

/** Call once from root layout. */
export function bindAndroidAutoBridge(): () => void {
  if (Platform.OS !== 'android' || subscribed) return () => undefined;
  subscribed = true;
  const unbindSync = bindAndroidAutoSessionSync();

  const onUrl = (e: { url: string }) => {
    void handleUrl(e.url).catch((err) => {
      console.warn('[android-auto] url handler', err);
    });
  };
  const sub = Linking.addEventListener('url', onUrl);
  void Linking.getInitialURL().then((u) => {
    if (u) void handleUrl(u).catch(() => undefined);
  });

  const onNativeCmd = (payload: MediaCommand) => {
    void handleCommand(payload);
  };
  const emitterSub = DeviceEventEmitter.addListener(
    'HomeCinemaMediaCommand',
    onNativeCmd
  );
  // Some RN versions deliver native module events only via NativeEventEmitter.
  let nativeSub: { remove: () => void } | null = null;
  try {
    if (NativeModules.HomeCinemaMedia) {
      const ne = new NativeEventEmitter(NativeModules.HomeCinemaMedia);
      nativeSub = ne.addListener('HomeCinemaMediaCommand', onNativeCmd);
    }
  } catch {
    /* DeviceEventEmitter path is enough when emit goes through RCTDeviceEventEmitter */
  }

  const unsubMusic = musicPlaybackController.subscribe(() => {
    const snap = musicPlaybackController.snapshot();
    const t = snap.track;
    if (t) {
      pushAndroidAutoRecentTrack({
        root: t.root,
        path: t.path,
        title: t.title,
        artist: t.artist,
        posterUri: t.posterUri,
      });
    }
  });

  void syncAndroidAutoBrowseTree();
  const browseTimer = setInterval(() => {
    void syncAndroidAutoBrowseTree();
  }, 15 * 60_000);

  return () => {
    subscribed = false;
    unbindSync();
    unsubMusic();
    sub.remove();
    emitterSub.remove();
    nativeSub?.remove();
    clearInterval(browseTimer);
  };
}
