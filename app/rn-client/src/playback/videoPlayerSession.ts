/**
 * Persist last theater player route so shade notification / cold start can reopen it.
 */

import * as SecureStore from 'expo-secure-store';
import { Platform } from 'react-native';

const KEY = 'hc.rn.lastVideoPlayer';

export type LastVideoPlayer = {
  path: string;
  root: number;
  title?: string;
};

let memory: LastVideoPlayer | null = null;

async function persist(value: string | null): Promise<void> {
  if (Platform.OS === 'web') return;
  try {
    if (value == null) await SecureStore.deleteItemAsync(KEY);
    else await SecureStore.setItemAsync(KEY, value);
  } catch {
    /* ignore */
  }
}

export function setLastVideoPlayerRoute(opts: LastVideoPlayer): void {
  memory = { ...opts };
  void persist(JSON.stringify(memory));
}

export function clearLastVideoPlayerRoute(): void {
  memory = null;
  void persist(null);
}

export function getLastVideoPlayerRoute(): LastVideoPlayer | null {
  return memory;
}

export async function hydrateLastVideoPlayerRoute(): Promise<LastVideoPlayer | null> {
  if (memory) return memory;
  if (Platform.OS === 'web') return null;
  try {
    const raw = await SecureStore.getItemAsync(KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as LastVideoPlayer;
    if (parsed?.path) {
      memory = parsed;
      return memory;
    }
  } catch {
    /* ignore */
  }
  return null;
}
