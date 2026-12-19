import {
  deleteCachedArtistMeta,
  getCachedArtistMeta,
  upsertCachedArtistMeta,
  type CachedArtistMeta,
} from "./artist-meta-cache.js";
import { fanartMusicArtistPortraitUrl } from "./fanart-client.js";
import { musicBrainzArtistWikidataId } from "./musicbrainz-client.js";
import { ensurePosterCached } from "./poster-cache.js";
import { wikidataArtistBio } from "./wikidata-client.js";

/** Backfill server poster cache when Fanart URLs (often Wikimedia) were stored without a local key. */
export async function hydrateArtistMetaPosterCache(
  meta: CachedArtistMeta
): Promise<CachedArtistMeta> {
  if (meta.posterLocalKey?.trim()) return meta;
  const imageUrl = meta.imageUrl?.trim();
  if (!imageUrl?.startsWith("http://") && !imageUrl?.startsWith("https://")) {
    return meta;
  }
  const posterLocalKey = await ensurePosterCached(imageUrl);
  if (!posterLocalKey) return meta;
  const next: CachedArtistMeta = {
    ...meta,
    posterLocalKey,
    updatedAt: new Date().toISOString(),
  };
  await upsertCachedArtistMeta(next);
  return next;
}

export async function resolveArtistMeta(
  artistMbid: string,
  options: { refresh?: boolean } = {}
): Promise<CachedArtistMeta> {
  const k = artistMbid.trim().toLowerCase();
  if (!/^[0-9a-f-]{36}$/.test(k)) {
    throw new Error("bad_artist_mbid");
  }

  if (!options.refresh) {
    const cached = await getCachedArtistMeta(k);
    if (cached) return cached;
  } else {
    await deleteCachedArtistMeta(k);
  }

  const imageUrl = await fanartMusicArtistPortraitUrl(k);
  let posterLocalKey: string | null = null;
  if (imageUrl) {
    posterLocalKey = await ensurePosterCached(imageUrl);
  }

  let description: string | null = null;
  try {
    const qid = await musicBrainzArtistWikidataId(k);
    if (qid) {
      description = await wikidataArtistBio(qid);
    }
  } catch {
    /* bio is best-effort */
  }

  let meta: CachedArtistMeta = {
    artistMbid: k,
    imageUrl,
    posterLocalKey,
    description,
    updatedAt: new Date().toISOString(),
  };
  if (!meta.posterLocalKey && meta.imageUrl) {
    meta = await hydrateArtistMetaPosterCache(meta);
  }
  await upsertCachedArtistMeta(meta);
  return meta;
}
