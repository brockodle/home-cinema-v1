import path from "node:path";
import type { Context } from "hono";
import { isMetadataExternalFetchBlocked } from "./metadata-external-fetch-gate.js";
import {
  buildLibraryFileMetadata,
  finalizeLibraryMetadataCacheWrite,
} from "./library-metadata-resolve.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import {
  ffprobeHttpDurationSecondsAsync,
  isFfmpegAvailable,
} from "./remux.js";
import {
  tmdbImageUrl,
  tmdbMovieRelatedLists,
  tmdbTvSeasonPoster,
  type TmdbMovieSummary,
} from "./tmdb-client.js";
import {
  extractTvdbSeriesIdFromArtworkUrl,
  isTvdbSeriesHeroBackdropUrl,
  tvdbSeasonPosterUrlsCached,
} from "./tvdb-client.js";
import { resolveAndCacheTvSeriesHeroBackdrop } from "./tv-hero-backdrop.js";
import { isAudioFile, isVideoFile } from "./parse-media-name.js";
import {
  catalogItemFromVideoMeta,
  inferCatalogCategory,
  patchCatalogItemsByPath,
} from "./library-catalog.js";
import { libraryMetadataCacheKey } from "./library-catalog-path.js";
import {
  inferCreditStartSec,
  probeChaptersForLibraryFile,
  type MediaChapter,
} from "./media-chapters-probe.js";

function readChaptersFromMeta(
  meta: Record<string, unknown>
): MediaChapter[] | null {
  const raw = meta["chapters"];
  if (!Array.isArray(raw) || raw.length === 0) return null;
  const out: MediaChapter[] = [];
  for (const row of raw) {
    if (!row || typeof row !== "object") continue;
    const o = row as Record<string, unknown>;
    const start =
      typeof o["startSec"] === "number"
        ? o["startSec"]
        : typeof o["startSec"] === "string"
          ? Number(o["startSec"])
          : NaN;
    const end =
      typeof o["endSec"] === "number"
        ? o["endSec"]
        : typeof o["endSec"] === "string"
          ? Number(o["endSec"])
          : NaN;
    if (!Number.isFinite(start) || start < 0) continue;
    if (!Number.isFinite(end) || end <= start) continue;
    const title =
      typeof o["title"] === "string" ? o["title"].trim() : "";
    out.push({ startSec: start, endSec: end, title });
  }
  return out.length > 0 ? out.sort((a, b) => a.startSec - b.startSec) : null;
}

function inferCreditStartSecFromChapters(
  chapters: MediaChapter[],
  durationSec: number
): number | null {
  return inferCreditStartSec(chapters, durationSec);
}

function smbFileHttpUrl(c: Context, entry: LibraryRootEntry, rel: string): string {
  const u = new URL(c.req.url);
  const origin = `${u.protocol}//${u.host}`;
  const qs = new URLSearchParams();
  qs.set("root", String(entry.id));
  qs.set("path", rel);
  // ffprobe needs wide Range reads (sometimes from the tail). Allow it to request
  // larger spans than the default client chunk clamp.
  qs.set("probe", "1");
  return `${origin}/api/library/file?${qs.toString()}`;
}

function mergeSeasonPosters(
  existing: unknown,
  incoming: { season: number; posterUrl: string }[]
): Array<Record<string, unknown>> {
  const bySeason = new Map<number, Record<string, unknown>>();
  if (Array.isArray(existing)) {
    for (const row of existing) {
      if (!row || typeof row !== "object") continue;
      const r = row as Record<string, unknown>;
      const sn = r["season"];
      const season = typeof sn === "number" ? sn : Number(sn);
      if (!Number.isFinite(season) || season < 0) continue;
      const pu = r["posterUrl"];
      const lk = r["posterLocalKey"];
      const o: Record<string, unknown> = { season: Math.floor(season) };
      if (typeof pu === "string" && pu.trim()) o["posterUrl"] = pu.trim();
      if (typeof lk === "string" && lk.trim()) o["posterLocalKey"] = lk.trim();
      bySeason.set(Math.floor(season), o);
    }
  }
  for (const sp of incoming) {
    const prev = bySeason.get(sp.season) ?? { season: sp.season };
    prev["season"] = sp.season;
    prev["posterUrl"] = sp.posterUrl;
    delete prev["posterLocalKey"];
    bySeason.set(sp.season, prev);
  }
  return [...bySeason.values()].sort(
    (a, b) => (a["season"] as number) - (b["season"] as number)
  );
}

function metaPersistFingerprint(meta: Record<string, unknown>): string {
  return JSON.stringify({
    durationSec: meta["durationSec"],
    videoWidth: meta["videoWidth"],
    videoHeight: meta["videoHeight"],
    pictureCropLeft: meta["pictureCropLeft"],
    pictureCropRight: meta["pictureCropRight"],
    pictureCropTop: meta["pictureCropTop"],
    pictureCropBottom: meta["pictureCropBottom"],
    activePictureWidth: meta["activePictureWidth"],
    activePictureHeight: meta["activePictureHeight"],
    displayAspectRatio: meta["displayAspectRatio"],
    pictureBoundsConfidence: meta["pictureBoundsConfidence"],
    pictureBoundsProbedAt: meta["pictureBoundsProbedAt"],
    creditStartSec: meta["creditStartSec"],
    posterLocalKey: meta["posterLocalKey"],
    backdropLocalKey: meta["backdropLocalKey"],
    seasonPosters: meta["seasonPosters"],
    topCast: meta["topCast"],
    directors: meta["directors"],
    writers: meta["writers"],
    studios: meta["studios"],
    keywords: meta["keywords"],
    imdbId: meta["imdbId"],
  });
}

function readPositiveDimension(v: unknown): number | null {
  const n = Number(v);
  if (!Number.isFinite(n) || n <= 0) return null;
  return Math.floor(n);
}

function readPositiveDurationSecField(
  v: unknown
): number | null {
  if (typeof v === "number" && Number.isFinite(v) && v >= 1) return v;
  if (typeof v === "string") {
    const n = Number(v);
    if (Number.isFinite(n) && n >= 1) return n;
  }
  return null;
}

/**
 * When the disk metadata cache already has a probed file duration, skip ffprobe.
 * Do not treat TMDB `runtime` (minutes) as duration — it is often rounded up by
 * 1–2 minutes vs the file and breaks binge EOF / playhead accuracy.
 */
function canSkipFfprobeForBundle(
  meta: Record<string, unknown>,
  refreshMeta: boolean
): boolean {
  if (refreshMeta) return false;
  return readPositiveDurationSecField(meta["durationSec"]) != null;
}

function bundleSeasonPostersFromMeta(meta: Record<string, unknown>): {
  season: number;
  posterUrl: string;
  posterLocalKey?: string;
}[] {
  const sp = meta["seasonPosters"];
  if (!Array.isArray(sp)) return [];
  const out: { season: number; posterUrl: string; posterLocalKey?: string }[] = [];
  for (const row of sp) {
    if (!row || typeof row !== "object") continue;
    const r = row as Record<string, unknown>;
    const sn = r["season"];
    const season = typeof sn === "number" ? sn : Number(sn);
    if (!Number.isFinite(season) || season < 0) continue;
    const pu = typeof r["posterUrl"] === "string" ? r["posterUrl"].trim() : "";
    const lkRaw = r["posterLocalKey"];
    const lk = typeof lkRaw === "string" ? lkRaw.trim() : "";
    if (!pu && !lk) continue;
    if (lk) {
      out.push({ season: Math.floor(season), posterUrl: pu, posterLocalKey: lk });
    } else {
      out.push({ season: Math.floor(season), posterUrl: pu });
    }
  }
  return out.sort((a, b) => a.season - b.season);
}

export type SmbItemDetailBundle = {
  meta: Record<string, unknown>;
  durationSec: number | null;
  creditStartSec: number | null;
  seasonPosters: { season: number; posterUrl: string; posterLocalKey?: string }[];
  /** TV show hub hero (type-3 Background, cached on server when possible). */
  seriesHeroBackdrop?: {
    backdropUrl: string;
    backdropLocalKey: string | null;
    bytesCached: number;
    acquired: boolean;
  };
  relatedMovies?: { tmdbId: number; title: string; posterUrl: string | null }[];
  chapters?: { startSec: number; endSec: number; title: string }[];
};

/**
 * One round-trip for the native detail UI: cached Library metadata + optional ffprobe
 * (only when duration is still unknown) + optional per-season posters when refreshing.
 * Merges into metadata cache and refreshes the catalog row when anything new was stored locally.
 */
export async function buildLibraryItemDetailBundle(
  c: Context,
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  options: { refreshMeta?: boolean } = {}
): Promise<SmbItemDetailBundle> {
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  const refreshMeta = options.refreshMeta === true;
  const meta = await buildLibraryFileMetadata(storage, entry, rel, {
    refresh: refreshMeta,
  });

  const fpBefore = metaPersistFingerprint(meta);

  let durationSec: number | null = null;
  if ((isVideoFile(base) || isAudioFile(base)) && isFfmpegAvailable()) {
    const skipDurationProbe = canSkipFfprobeForBundle(meta, refreshMeta);
    if (skipDurationProbe) {
      durationSec = readPositiveDurationSecField(meta["durationSec"]);
    } else {
      durationSec = await ffprobeHttpDurationSecondsAsync(
        smbFileHttpUrl(c, entry, rel)
      );
    }
  }

  if (durationSec != null && durationSec > 0) {
    meta["durationSec"] = durationSec;
  }

  let creditStartSec: number | null = readPositiveDurationSecField(
    meta["creditStartSec"]
  );
  let chapters:
    | { startSec: number; endSec: number; title: string }[]
    | undefined;
  if (isVideoFile(base) && isFfmpegAvailable()) {
    // Always surface chapters when known. Do not skip the chapter probe solely
    // because creditStartSec is cached — that omitted chapters[] for Soft Stack.
    const cachedChapters = readChaptersFromMeta(meta);
    if (cachedChapters != null && cachedChapters.length > 0 && !refreshMeta) {
      chapters = cachedChapters;
      if (creditStartSec == null && durationSec != null && durationSec > 0) {
        creditStartSec = inferCreditStartSecFromChapters(
          cachedChapters,
          durationSec
        );
      }
    } else {
      const probed = await probeChaptersForLibraryFile(
        entry.id,
        rel,
        durationSec
      );
      if (probed) {
        chapters = probed.chapters;
        if (probed.creditStartSec != null) {
          creditStartSec = probed.creditStartSec;
        } else if (
          creditStartSec == null &&
          durationSec != null &&
          durationSec > 0
        ) {
          creditStartSec = inferCreditStartSecFromChapters(
            probed.chapters,
            durationSec
          );
        }
        meta["chapters"] = probed.chapters;
        if (creditStartSec != null) {
          meta["creditStartSec"] = creditStartSec;
        }
      }
    }
  }

  let seasonPosters: { season: number; posterUrl: string }[] = [];
  if (meta.kind === "tv" && refreshMeta) {
    try {
      const src = meta.source;
      if (src === "tvdb" && meta.tvdbId != null) {
        const sid = String(meta.tvdbId).trim();
        if (sid) {
          seasonPosters = await tvdbSeasonPosterUrlsCached(sid);
        }
      } else if (src === "tmdb" && meta.tmdbId != null) {
        const tid = Number(meta.tmdbId);
        const sn = meta.season;
        const seasonNum =
          typeof sn === "number"
            ? sn
            : typeof sn === "string"
              ? Number(sn)
              : NaN;
        if (
          Number.isFinite(tid) &&
          Number.isFinite(seasonNum) &&
          seasonNum >= 0
        ) {
          const url = await tmdbTvSeasonPoster(
            Math.floor(tid),
            Math.floor(seasonNum)
          );
          if (url) {
            seasonPosters = [
              { season: Math.floor(seasonNum), posterUrl: url },
            ];
          }
        }
      }
    } catch {
      /* season posters are optional */
    }
  }

  if (seasonPosters.length > 0) {
    meta["seasonPosters"] = mergeSeasonPosters(meta["seasonPosters"], seasonPosters);
  }

  let seriesHeroBackdrop: SmbItemDetailBundle["seriesHeroBackdrop"];
  if (meta.kind === "tv") {
    let tvdbId =
      meta["tvdbId"] != null ? String(meta["tvdbId"]).trim() : "";
    if (!tvdbId && typeof meta["backdropUrl"] === "string") {
      tvdbId =
        extractTvdbSeriesIdFromArtworkUrl(meta["backdropUrl"]) ?? "";
    }
    const currentBackdrop = meta["backdropUrl"];
    const needsHero =
      refreshMeta ||
      !isTvdbSeriesHeroBackdropUrl(
        typeof currentBackdrop === "string" ? currentBackdrop : ""
      );
    if (tvdbId && needsHero) {
      try {
        const hero = await resolveAndCacheTvSeriesHeroBackdrop(
          tvdbId,
          currentBackdrop
        );
        if (hero.ok && hero.backdropUrl) {
          seriesHeroBackdrop = {
            backdropUrl: hero.backdropUrl,
            backdropLocalKey: hero.backdropLocalKey,
            bytesCached: hero.bytesCached,
            acquired: hero.bytesCached >= 32,
          };
          meta["backdropUrl"] = hero.backdropUrl;
          if (hero.backdropLocalKey) {
            meta["backdropLocalKey"] = hero.backdropLocalKey;
          } else {
            delete meta["backdropLocalKey"];
          }
        }
      } catch {
        /* hero backdrop is optional */
      }
    }
  }

  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  try {
    await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, base);
    const fpAfter = metaPersistFingerprint(meta);
    const tvSeasonArtReady =
      refreshMeta &&
      meta.kind === "tv" &&
      Array.isArray(meta.seasonPosters) &&
      (meta.seasonPosters as unknown[]).length > 0;
    if (fpAfter !== fpBefore || tvSeasonArtReady) {
      const category = inferCatalogCategory(entry, rel, base);
      const sz = meta["size"];
      const fileSize =
        typeof sz === "number" && Number.isFinite(sz) ? sz : undefined;
      const item = catalogItemFromVideoMeta(
        entry.id,
        rel,
        base,
        category,
        meta,
        fileSize
      );
      await patchCatalogItemsByPath([{ root: entry.id, path: rel, item }]);
    }
  } catch (e) {
    console.warn(
      "[Home Cinema] item-detail-bundle: persist/hydrate skipped (returning meta anyway):",
      e
    );
  }

  let relatedMovies:
    | { tmdbId: number; title: string; posterUrl: string | null }[]
    | undefined;
  const kind = meta["kind"];
  const mid = meta["tmdbId"];
  if (
    kind === "movie" &&
    typeof mid === "number" &&
    Number.isFinite(mid) &&
    mid >= 1
  ) {
    if (isMetadataExternalFetchBlocked()) {
      return {
        meta,
        durationSec,
        creditStartSec,
        seasonPosters: bundleSeasonPostersFromMeta(meta),
        ...(chapters ? { chapters } : {}),
      };
    }
    try {
      const { recommendations, similar } = await tmdbMovieRelatedLists(mid);
      const seen = new Set<number>();
      const rows: { tmdbId: number; title: string; posterUrl: string | null }[] =
        [];
      const add = (list: TmdbMovieSummary[]) => {
        for (const m of list) {
          const id = Math.floor(Number(m.id));
          if (!Number.isFinite(id) || id < 1 || seen.has(id)) continue;
          seen.add(id);
          rows.push({
            tmdbId: id,
            title: (m.title ?? "").trim() || `TMDB ${id}`,
            posterUrl: tmdbImageUrl(m.poster_path ?? null, "w342"),
          });
          if (rows.length >= 18) return;
        }
      };
      add(recommendations);
      add(similar);
      if (rows.length > 0) relatedMovies = rows;
    } catch {
      /* optional */
    }
  }

  return {
    meta,
    durationSec,
    creditStartSec,
    seasonPosters: bundleSeasonPostersFromMeta(meta),
    ...(seriesHeroBackdrop ? { seriesHeroBackdrop } : {}),
    ...(relatedMovies ? { relatedMovies } : {}),
    ...(chapters ? { chapters } : {}),
  };
}
