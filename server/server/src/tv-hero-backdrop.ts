import { ensurePosterCached, readPosterBytes } from "./poster-cache.js";
import {
  isTvdbSeriesBannerBackdropUrl,
  isTvdbSeriesHeroBackdropUrl,
  resolveTvdbSeriesBackgroundUrl,
  sanitizeTvdbSeriesBackdropUrl,
} from "./tvdb-client.js";

export type TvSeriesHeroBackdropResult = {
  ok: boolean;
  backdropUrl: string | null;
  backdropLocalKey: string | null;
  /** JPEG/PNG bytes available (cached on server or probed remotely). */
  bytesCached: number;
};

/**
 * Resolve TVDB type-3 Background (usually `/banners/fanart/original/…`) and
 * cache on the Home Cinema server so clients load same-origin poster bytes.
 */
export async function resolveAndCacheTvSeriesHeroBackdrop(
  tvdbId: string,
  currentBackdrop?: unknown
): Promise<TvSeriesHeroBackdropResult> {
  const id = String(tvdbId).trim();
  if (!id) {
    return {
      ok: false,
      backdropUrl: null,
      backdropLocalKey: null,
      bytesCached: 0,
    };
  }

  let backdropUrl = sanitizeTvdbSeriesBackdropUrl(currentBackdrop);
  if (!backdropUrl || !isTvdbSeriesHeroBackdropUrl(backdropUrl)) {
    backdropUrl = sanitizeTvdbSeriesBackdropUrl(
      await resolveTvdbSeriesBackgroundUrl(id, undefined)
    );
  }
  if (
    !backdropUrl ||
    !isTvdbSeriesHeroBackdropUrl(backdropUrl) ||
    isTvdbSeriesBannerBackdropUrl(backdropUrl)
  ) {
    return {
      ok: false,
      backdropUrl: null,
      backdropLocalKey: null,
      bytesCached: 0,
    };
  }

  const backdropLocalKey = await ensurePosterCached(backdropUrl);
  if (backdropLocalKey) {
    const hit = await readPosterBytes(backdropLocalKey);
    const bytesCached = hit?.body?.length ?? 0;
    return {
      ok: bytesCached >= 32,
      backdropUrl,
      backdropLocalKey,
      bytesCached,
    };
  }

  try {
    const r = await fetch(backdropUrl, { redirect: "follow" });
    if (!r.ok) {
      return {
        ok: false,
        backdropUrl,
        backdropLocalKey: null,
        bytesCached: 0,
      };
    }
    const buf = Buffer.from(await r.arrayBuffer());
    return {
      ok: buf.length >= 32,
      backdropUrl,
      backdropLocalKey: null,
      bytesCached: buf.length,
    };
  } catch {
    return {
      ok: false,
      backdropUrl,
      backdropLocalKey: null,
      bytesCached: 0,
    };
  }
}
