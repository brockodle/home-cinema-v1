/** Shared Jellyfin HTTP helpers (server-side watch sync + backfill script). */

export function jellyfinServerBaseUrl(): string {
  const raw = (process.env.JELLYFIN_SERVER_URL ?? "").trim();
  if (!raw) {
    throw new Error(
      "Set JELLYFIN_SERVER_URL (e.g. http://nas.example:8096/jellyfin)"
    );
  }
  return raw.replace(/\/+$/, "");
}

export function jellyfinApiKey(): string {
  const k = (process.env.JELLYFIN_API_KEY ?? "").trim();
  if (!k) throw new Error("Set JELLYFIN_API_KEY for Jellyfin API access");
  return k;
}

export function jellyfinUserId(): string {
  const id = (process.env.JELLYFIN_USER_ID ?? "").trim();
  if (!id) throw new Error("Set JELLYFIN_USER_ID (the Jellyfin user whose watch state syncs with Home Cinema)");
  return id;
}

/** True when server URL + API key + user id are all set (does not probe the network). */
export function jellyfinConfigured(): boolean {
  return Boolean(
    (process.env.JELLYFIN_SERVER_URL ?? "").trim() &&
      (process.env.JELLYFIN_API_KEY ?? "").trim() &&
      (process.env.JELLYFIN_USER_ID ?? "").trim()
  );
}

export type JellyfinFetchOpts = {
  method?: "GET" | "POST" | "DELETE";
  body?: unknown;
};

/** `path` must start with `/`; sent with `X-Emby-Token` auth (works for both Jellyfin + Emby-compatible servers). */
export async function jellyfinFetchJson(
  path: string,
  opts?: JellyfinFetchOpts
): Promise<unknown> {
  const base = jellyfinServerBaseUrl();
  const key = jellyfinApiKey();
  const p = path.startsWith("/") ? path : `/${path}`;
  const url = `${base}${p}`;
  const r = await fetch(url, {
    method: opts?.method ?? "GET",
    headers: {
      Accept: "application/json",
      "X-Emby-Token": key,
      ...(opts?.body !== undefined ? { "Content-Type": "application/json" } : {}),
    },
    ...(opts?.body !== undefined ? { body: JSON.stringify(opts.body) } : {}),
  });
  if (!r.ok) {
    const t = await r.text().catch(() => "");
    throw new Error(`Jellyfin HTTP ${r.status} for ${p}: ${t.slice(0, 400)}`);
  }
  const text = await r.text();
  if (!text.trim()) return null;
  try {
    return JSON.parse(text) as unknown;
  } catch {
    return null;
  }
}

/** Subset of Jellyfin `UserItemDataDto` we read/write for watch sync. */
export type JellyfinUserData = {
  PlaybackPositionTicks?: number;
  PlayCount?: number;
  Played?: boolean;
  LastPlayedDate?: string;
  PlayedPercentage?: number;
};

/** Subset of Jellyfin `BaseItemDto` we read for watch sync (movies + episodes). */
export type JellyfinItem = {
  Id: string;
  Name?: string;
  Type?: string;
  Path?: string;
  RunTimeTicks?: number;
  UserData?: JellyfinUserData;
};

export type JellyfinItemsResponse = {
  Items?: JellyfinItem[];
  TotalRecordCount?: number;
};
