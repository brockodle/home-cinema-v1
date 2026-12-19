import * as SecureStore from 'expo-secure-store';
import { readHomeCinemaRuntimeConfig } from '../config/runtimeConfig';

const KEY = 'homecinema.immich.apiKey';
const BASE_KEY = 'homecinema.immich.baseUrl';

export async function getImmichApiKey(): Promise<string | null> {
  try {
    return await SecureStore.getItemAsync(KEY);
  } catch {
    return null;
  }
}

export async function setImmichApiKey(key: string): Promise<void> {
  await SecureStore.setItemAsync(KEY, key.trim());
}

export async function getImmichBaseUrl(): Promise<string | null> {
  try {
    return await SecureStore.getItemAsync(BASE_KEY);
  } catch {
    return null;
  }
}

export async function setImmichBaseUrl(url: string): Promise<void> {
  await SecureStore.setItemAsync(BASE_KEY, url.replace(/\/+$/, ''));
}

/** Normalize to Flutter-style Immich API root: `{origin}/api` (no trailing slash). */
function normalizeImmichApiBase(raw: string): string {
  let b = raw.trim().replace(/\/+$/, '');
  if (!b) return b;
  if (!/\/api$/i.test(b)) b = `${b}/api`;
  return b;
}

/**
 * Immich REST client. `base` is `{origin}/api` — paths are Immich routes
 * without a second `/api` (avoids `/api/api/search/metadata`).
 */
export class ImmichApiClient {
  constructor(
    public base: string,
    public apiKey: string
  ) {
    this.base = normalizeImmichApiBase(base);
  }

  private headers(): HeadersInit {
    return {
      Accept: 'application/json',
      'x-api-key': this.apiKey,
    };
  }

  private url(path: string): string {
    const p = path.startsWith('/') ? path : `/${path}`;
    return `${this.base}${p}`;
  }

  async ping(): Promise<boolean> {
    try {
      const r = await fetch(this.url('/server/ping'), {
        headers: this.headers(),
      });
      return r.ok;
    } catch {
      return false;
    }
  }

  async albums(): Promise<unknown[]> {
    const r = await fetch(this.url('/albums'), { headers: this.headers() });
    if (!r.ok) throw new Error(`Immich albums ${r.status}`);
    const j = (await r.json()) as unknown;
    return Array.isArray(j) ? j : [];
  }

  async album(albumId: string): Promise<Record<string, unknown>> {
    const r = await fetch(this.url(`/albums/${encodeURIComponent(albumId)}`), {
      headers: this.headers(),
    });
    if (!r.ok) throw new Error(`Immich album ${r.status}`);
    return (await r.json()) as Record<string, unknown>;
  }

  async searchAssets(opts?: {
    size?: number;
    /** Prefer newest first for home collage. */
    recentFirst?: boolean;
  }): Promise<Record<string, unknown>> {
    const body: Record<string, unknown> = {
      size: opts?.size ?? 48,
      page: 1,
    };
    if (opts?.recentFirst !== false) {
      body.order = 'desc';
      // Immich accepts createdAt / fileCreatedAt depending on version.
      body.orderBy = 'fileCreatedAt';
    }
    const r = await fetch(this.url('/search/metadata'), {
      method: 'POST',
      headers: { ...this.headers(), 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    if (!r.ok) throw new Error(`Immich search ${r.status}`);
    return (await r.json()) as Record<string, unknown>;
  }

  /** Flutter ImmichUrls.thumbnail — Immich requires `size`. */
  thumbnailUrl(
    assetId: string,
    size: 'preview' | 'thumbnail' | 'fullsize' | 'original' = 'preview'
  ): string {
    return this.url(
      `/assets/${encodeURIComponent(assetId)}/thumbnail?size=${encodeURIComponent(size)}`
    );
  }
}

export async function createImmichClientFromStore(): Promise<ImmichApiClient | null> {
  const [storedBase, storedKey] = await Promise.all([
    getImmichBaseUrl(),
    getImmichApiKey(),
  ]);
  const baked = readHomeCinemaRuntimeConfig();
  // Prefer secure-store overrides; fall back to baked APK / .env (same as Flutter).
  let base = (storedBase || baked.immichBaseUrl || '').trim();
  const key = (storedKey || baked.immichApiKey || '').trim();
  if (!key) return null;
  if (!base) {
    // Derive from Home Cinema origin: {scheme}://{host}/api
    try {
      const u = new URL(baked.baseUrl);
      base = `${u.protocol}//${u.host}/api`;
    } catch {
      return null;
    }
  }
  return new ImmichApiClient(base, key);
}
