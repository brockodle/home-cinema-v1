import {
  isMetadataExternalFetchBlocked,
  MetadataExternalFetchPausedError,
} from "./metadata-external-fetch-gate.js";

const FANART_MUSIC_BASE = "https://webservice.fanart.tv/v3/music";

function fanartApiKey(): string | null {
  const k = (process.env.FANART_TV_API_KEY ?? "").trim();
  return k.length > 0 ? k : null;
}

function fanartFetchTimeoutMs(): number {
  const raw = (process.env.FANART_TV_FETCH_TIMEOUT_MS ?? "10000").trim();
  const n = Number(raw);
  if (Number.isFinite(n) && n >= 3000) return Math.min(60_000, Math.floor(n));
  return 10_000;
}

type FanartThumb = {
  url?: string;
  likes?: string | number;
};

function pickBestArtistThumb(
  thumbs: FanartThumb[] | undefined
): string | null {
  if (!Array.isArray(thumbs) || thumbs.length === 0) return null;
  let best: { url: string; likes: number } | null = null;
  for (const t of thumbs) {
    const url = typeof t.url === "string" ? t.url.trim() : "";
    if (!url.startsWith("http://") && !url.startsWith("https://")) continue;
    const likesRaw = t.likes;
    const likes =
      typeof likesRaw === "number"
        ? likesRaw
        : typeof likesRaw === "string"
          ? Number(likesRaw)
          : 0;
    const score = Number.isFinite(likes) ? likes : 0;
    if (!best || score > best.likes) {
      best = { url, likes: score };
    }
  }
  return best?.url ?? null;
}

/**
 * Fanart.tv artist portrait (artistthumb) by MusicBrainz artist MBID.
 * Returns null when API key is missing, artist has no thumb, or fetch fails.
 */
export async function fanartMusicArtistPortraitUrl(
  artistMbid: string
): Promise<string | null> {
  const apiKey = fanartApiKey();
  if (!apiKey) return null;
  const id = artistMbid.trim().toLowerCase();
  if (!/^[0-9a-f-]{36}$/.test(id)) return null;
  if (isMetadataExternalFetchBlocked()) {
    throw new MetadataExternalFetchPausedError();
  }
  const u = `${FANART_MUSIC_BASE}/${encodeURIComponent(id)}?api_key=${encodeURIComponent(apiKey)}`;
  try {
    const r = await fetch(u, {
      headers: {
        Accept: "application/json",
        "User-Agent": "HomeCinema/1.0 (music artist portraits)",
      },
      signal: AbortSignal.timeout(fanartFetchTimeoutMs()),
    });
    if (!r.ok) return null;
    const j = (await r.json()) as { artistthumb?: FanartThumb[] };
    return pickBestArtistThumb(j.artistthumb);
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return null;
  }
}

export function fanartTvApiKeyConfigured(): boolean {
  return fanartApiKey() != null;
}
