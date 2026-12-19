let appListCache: Map<string, string> | null = null;
let appListLoadedAt = 0;

export function steamWebApiConfigured(): boolean {
  return Boolean((process.env.STEAM_WEB_API_KEY ?? "").trim());
}

function apiKey(): string {
  return (process.env.STEAM_WEB_API_KEY ?? "").trim();
}

async function loadAppList(): Promise<Map<string, string>> {
  const now = Date.now();
  if (appListCache && now - appListLoadedAt < 24 * 60 * 60 * 1000) {
    return appListCache;
  }
  const key = apiKey();
  if (!key) return new Map();
  const url = `https://api.steampowered.com/ISteamApps/GetAppList/v2/?key=${encodeURIComponent(key)}`;
  const r = await fetch(url);
  if (!r.ok) return new Map();
  const j = (await r.json()) as {
    applist?: { apps?: { appid: number; name: string }[] };
  };
  const map = new Map<string, string>();
  for (const app of j.applist?.apps ?? []) {
    map.set(String(app.appid), app.name);
  }
  appListCache = map;
  appListLoadedAt = now;
  return map;
}

export async function steamWebLookupName(
  steamAppId: string
): Promise<string | null> {
  if (!steamWebApiConfigured()) return null;
  const map = await loadAppList();
  return map.get(steamAppId) ?? null;
}

/** Reset cache (tests). */
export function steamWebResetCacheForTests(): void {
  appListCache = null;
  appListLoadedAt = 0;
}
