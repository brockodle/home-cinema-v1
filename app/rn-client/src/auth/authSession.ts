import { Platform } from 'react-native';

const TOKEN_KEY = 'homecinema.auth.token';
const USER_KEY = 'homecinema.auth.user';
const BASE_URL_KEY = 'homecinema.api.baseUrl';

type MemoryStore = Map<string, string>;
const memory: MemoryStore = new Map();

async function storageGet(key: string): Promise<string | null> {
  if (Platform.OS === 'web') {
    try {
      if (typeof localStorage !== 'undefined') {
        return localStorage.getItem(key);
      }
    } catch {
      /* ignore */
    }
    return memory.get(key) ?? null;
  }
  try {
    // Dynamic import keeps vitest free of native SecureStore when unused.
    const SecureStore = await import('expo-secure-store');
    return await SecureStore.getItemAsync(key);
  } catch {
    return memory.get(key) ?? null;
  }
}

async function storageSet(key: string, value: string): Promise<void> {
  memory.set(key, value);
  if (Platform.OS === 'web') {
    try {
      if (typeof localStorage !== 'undefined') localStorage.setItem(key, value);
    } catch {
      /* ignore */
    }
    return;
  }
  try {
    const SecureStore = await import('expo-secure-store');
    await SecureStore.setItemAsync(key, value);
  } catch {
    /* memory already set */
  }
}

async function storageDelete(key: string): Promise<void> {
  memory.delete(key);
  if (Platform.OS === 'web') {
    try {
      if (typeof localStorage !== 'undefined') localStorage.removeItem(key);
    } catch {
      /* ignore */
    }
    return;
  }
  try {
    const SecureStore = await import('expo-secure-store');
    await SecureStore.deleteItemAsync(key);
  } catch {
    /* ignore */
  }
}

export type AuthUser = {
  id: string;
  email: string;
  sessionVersion: number;
};

let cachedToken: string | null | undefined;

export function getAuthTokenSync(): string | null {
  return cachedToken ?? null;
}

export async function loadAuthToken(): Promise<string | null> {
  const t = await storageGet(TOKEN_KEY);
  cachedToken = t;
  return t;
}

export async function saveAuthSession(
  token: string,
  user: AuthUser
): Promise<void> {
  cachedToken = token;
  await storageSet(TOKEN_KEY, token);
  await storageSet(USER_KEY, JSON.stringify(user));
}

export async function loadAuthUser(): Promise<AuthUser | null> {
  const raw = await storageGet(USER_KEY);
  if (!raw) return null;
  try {
    const u = JSON.parse(raw) as AuthUser;
    if (u && typeof u.id === 'string' && typeof u.email === 'string') return u;
  } catch {
    /* ignore */
  }
  return null;
}

export async function clearAuthSession(): Promise<void> {
  cachedToken = null;
  await storageDelete(TOKEN_KEY);
  await storageDelete(USER_KEY);
}

export async function getStoredApiBaseUrl(): Promise<string | null> {
  const v = await storageGet(BASE_URL_KEY);
  return v?.trim() ? v.trim().replace(/\/+$/, '') : null;
}

export async function setStoredApiBaseUrl(url: string): Promise<void> {
  const trimmed = url.trim().replace(/\/+$/, '');
  if (!trimmed) {
    await storageDelete(BASE_URL_KEY);
    return;
  }
  await storageSet(BASE_URL_KEY, trimmed);
}

export function authBearerHeaders(
  extra?: Record<string, string>
): Record<string, string> {
  const h: Record<string, string> = { ...(extra ?? {}) };
  const token = getAuthTokenSync();
  if (token) h.Authorization = `Bearer ${token}`;
  return h;
}

/** Append access_token for players / Image that cannot set Authorization. */
export function withAccessToken(url: string): string {
  const token = getAuthTokenSync();
  if (!token) return url;
  try {
    const u = new URL(url);
    if (!u.searchParams.has('access_token')) {
      u.searchParams.set('access_token', token);
    }
    return u.toString();
  } catch {
    const sep = url.includes('?') ? '&' : '?';
    return `${url}${sep}access_token=${encodeURIComponent(token)}`;
  }
}

type UnauthorizedListener = () => void;
const unauthorizedListeners = new Set<UnauthorizedListener>();

export function onUnauthorized(listener: UnauthorizedListener): () => void {
  unauthorizedListeners.add(listener);
  return () => unauthorizedListeners.delete(listener);
}

export function notifyUnauthorized(): void {
  for (const l of unauthorizedListeners) {
    try {
      l();
    } catch {
      /* ignore */
    }
  }
}
