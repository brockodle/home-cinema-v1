import { Platform } from 'react-native';
import { resolveHomeCinemaBaseUrl } from '../api/homeCinemaClient';

const KEY = 'homecinema.playback.dataSaver';

let cached: boolean | null = null;

function isPrivateHost(hostname: string): boolean {
  if (
    hostname === 'localhost' ||
    hostname === '127.0.0.1' ||
    hostname === '::1'
  ) {
    return true;
  }
  if (/^192\.168\.\d+\.\d+$/.test(hostname)) return true;
  if (/^10\.\d+\.\d+\.\d+$/.test(hostname)) return true;
  if (/^172\.(1[6-9]|2\d|3[0-1])\.\d+\.\d+$/.test(hostname)) return true;
  return false;
}

/** True when API base is LAN / loopback (cast + full remux copy OK). */
export function isLanApiBase(baseUrl?: string): boolean {
  try {
    const u = new URL(baseUrl ?? resolveHomeCinemaBaseUrl());
    return isPrivateHost(u.hostname);
  } catch {
    return false;
  }
}

export function getDataSaverSync(): boolean {
  return cached === true;
}

export async function loadDataSaver(): Promise<boolean> {
  if (cached != null) return cached;
  try {
    if (Platform.OS === 'web') {
      const v =
        typeof localStorage !== 'undefined'
          ? localStorage.getItem(KEY)
          : null;
      cached = v === '1';
      return cached;
    }
    const SecureStore = await import('expo-secure-store');
    const v = await SecureStore.getItemAsync(KEY);
    cached = v === '1';
    return cached;
  } catch {
    cached = false;
    return false;
  }
}

export async function setDataSaver(on: boolean): Promise<void> {
  cached = on;
  const v = on ? '1' : '0';
  try {
    if (Platform.OS === 'web') {
      if (typeof localStorage !== 'undefined') localStorage.setItem(KEY, v);
      return;
    }
    const SecureStore = await import('expo-secure-store');
    await SecureStore.setItemAsync(KEY, v);
  } catch {
    /* memory cache still set */
  }
}

/**
 * Cap remux height for cellular / data-saver. Undefined = stream-copy when possible.
 */
export function remuxMaxHeightForRemote(): number | undefined {
  const remote = !isLanApiBase();
  const saver = getDataSaverSync();
  if (saver) return 480;
  if (remote) return 720;
  return undefined;
}
