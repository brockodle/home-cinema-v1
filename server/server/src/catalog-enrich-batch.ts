/**
 * Catalog enrichment: batch TheTVDB series + episode lookups per show folder, and
 * dedupe MusicBrainz `/recording` queries so incremental/full scans hit providers less often.
 */

import { availableParallelism, cpus } from "node:os";
import path from "node:path";
import type { ParsedVideoHint } from "./parse-media-name.js";
import {
  extractLooseYearFromTitle,
  isAudioFile,
  isVideoFile,
  parseTvEpisodeFileName,
  tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly,
  tvEpisodeTitleLooksLikeSeasonEpisodeFilenameHeadline,
} from "./parse-media-name.js";
import { resolveMusicFromMusicBrainzByQuerySafe } from "./musicbrainz-client.js";
import { parseStandardTvShowLayout } from "./library-path-hints.js";
import { parseVideoHintForPath } from "./library-metadata-resolve.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import { MetadataExternalFetchPausedError } from "./metadata-external-fetch-gate.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import {
  tvdbBuildEpisodesLookupForPairs,
  tvdbEpisodeLookupKey,
  tvdbFindEpisodeByTitleInSeason,
  tvdbLoadSeriesExtended,
  tvdbResolveSeriesBest,
  tvdbSeasonPosterUrlsCached,
  type TvdbEpisodeDetails,
} from "./tvdb-client.js";

export type CatalogTvdbEnrichPrefetch = {
  tv: NonNullable<Awaited<ReturnType<typeof tvdbResolveSeriesBest>>>;
  episodes: Map<string, TvdbEpisodeDetails>;
  seasonPosters?: { season: number; posterUrl: string }[];
};

export type CatalogEnrichPrefetchMaps = {
  tvPrefetchByPath: Map<string, CatalogTvdbEnrichPrefetch>;
  musicMbByQuery: Map<
    string,
    Awaited<ReturnType<typeof resolveMusicFromMusicBrainzByQuerySafe>>
  >;
};

export type CatalogEnrichFileRef = {
  root: number;
  path: string;
  fileName: string;
  category: "movie" | "tv" | "music" | "music_video";
};

function cpuParallelism(): number {
  try {
    const n = availableParallelism();
    if (Number.isFinite(n) && n > 0) return Math.floor(n);
  } catch {
    /* ignore */
  }
  const c = cpus()?.length ?? 1;
  return Math.max(1, c);
}

function normRel(p: string): string {
  return normalizeLibraryCatalogRelPath(p);
}

function rootEntry(
  roots: LibraryRootEntry[],
  rootId: number
): LibraryRootEntry | undefined {
  return roots.find((r) => r.id === rootId);
}

function tvShowBatchKey(
  entry: LibraryRootEntry,
  rel: string,
  hint: ParsedVideoHint & { kind: "tv" }
): string {
  const layout = parseStandardTvShowLayout(rel);
  const show = layout.showTitle?.replace(/\s+/g, " ").trim().toLowerCase();
  if (show) {
    return `${entry.id}|${show}`;
  }
  const t = String(hint.title ?? "")
    .replace(/\s+/g, " ")
    .trim()
    .toLowerCase();
  return `${entry.id}|title|${t}`;
}

export type CatalogEnrichPrefetchOptions = {
  /**
   * When true, skip batched MusicBrainz `/recording` prefetch. Use with per-file
   * [buildLibraryFileMetadata] `skipMusicBrainz` for a local-only catalog pass.
   */
  skipMusicBrainzPrefetch?: boolean;
  /**
   * Music-only: called after each distinct `/recording` query (dedupe batch).
   * Lets catalog status show progress while prefetch runs — otherwise the bar
   * stays at 0/N until prefetch finishes.
   */
  onMusicPrefetchProgress?: (completedQueries: number, totalQueries: number) => void;
  /** When true, reuse metadata cache MBIDs instead of re-querying MusicBrainz for prefetch. */
  skipMusicPrefetchForCached?: boolean;
};

/**
 * Parse hints and build TV + MusicBrainz prefetch maps for [enrichItems].
 */
export async function buildCatalogEnrichPrefetchMaps(
  storage: LibraryStoragePool,
  roots: LibraryRootEntry[],
  discovered: ReadonlyArray<CatalogEnrichFileRef>,
  siloRefresh: CatalogEnrichFileRef["category"] | undefined,
  opts?: CatalogEnrichPrefetchOptions
): Promise<CatalogEnrichPrefetchMaps> {
  const tvPrefetchByPath = new Map<string, CatalogTvdbEnrichPrefetch>();
  const musicMbByQuery = new Map<
    string,
    Awaited<ReturnType<typeof resolveMusicFromMusicBrainzByQuerySafe>>
  >();

  const skipTvBatch =
    siloRefresh === "movie" ||
    siloRefresh === "music" ||
    siloRefresh === "music_video";
  const skipMusicBatch =
    siloRefresh === "movie" ||
    siloRefresh === "tv" ||
    siloRefresh === "music_video";

  const tvIndices: number[] = [];
  for (let i = 0; i < discovered.length; i++) {
    const d = discovered[i]!;
    if (!skipTvBatch && isVideoFile(d.fileName) && !isAudioFile(d.fileName)) {
      tvIndices.push(i);
    }
  }

  const cpu = cpuParallelism();
  const parseConcRaw = Math.floor(
    Number((process.env.SMB_CATALOG_ENRICH_HINT_PARSE_CONCURRENCY ?? "").trim()) ||
      Math.min(8, Math.max(4, cpu))
  );
  const parseConcurrency = Math.min(
    16,
    Math.max(2, Number.isFinite(parseConcRaw) ? parseConcRaw : Math.min(8, Math.max(4, cpu)))
  );

  async function runPool<T>(indices: number[], fn: (idx: number) => Promise<T>) {
    const out = new Map<number, T>();
    let at = 0;
    async function worker(): Promise<void> {
      for (;;) {
        const i = at++;
        if (i >= indices.length) break;
        const idx = indices[i]!;
        const v = await fn(idx);
        out.set(idx, v);
      }
    }
    await Promise.all(
      Array.from({ length: Math.min(parseConcurrency, indices.length) }, () =>
        worker()
      )
    );
    return out;
  }

  if (tvIndices.length > 0) {
    const parsed = await runPool(tvIndices, async (idx) => {
      const d = discovered[idx]!;
      const entry = rootEntry(roots, d.root);
      if (!entry) return null;
      try {
        return await parseVideoHintForPath(storage, entry, d.path);
      } catch {
        return null;
      }
    });

    const groups = new Map<
      string,
      Array<{ idx: number; rel: string; hint: ParsedVideoHint & { kind: "tv" } }>
    >();
    for (const idx of tvIndices) {
      const ctx = parsed.get(idx);
      const d = discovered[idx]!;
      const entry = rootEntry(roots, d.root);
      if (!entry || !ctx || ctx.hint.kind !== "tv") continue;
      const hint = ctx.hint as ParsedVideoHint & { kind: "tv" };
      const key = tvShowBatchKey(entry, d.path, hint);
      const list = groups.get(key);
      const row = { idx, rel: d.path, hint };
      if (list) list.push(row);
      else groups.set(key, [row]);
    }

    const tvGrpRaw = Math.floor(
      Number((process.env.SMB_CATALOG_ENRICH_TV_BATCH_CONCURRENCY ?? "").trim()) || 3
    );
    const tvGroupConcurrency = Math.min(
      8,
      Math.max(1, Number.isFinite(tvGrpRaw) && tvGrpRaw > 0 ? tvGrpRaw : 3)
    );
    const groupKeys = [...groups.keys()];
    for (let g = 0; g < groupKeys.length; g += tvGroupConcurrency) {
      const slice = groupKeys.slice(g, g + tvGroupConcurrency);
      await Promise.all(
        slice.map(async (gk) => {
          const rows = groups.get(gk)!;
          if (rows.length === 0) return;
          const first = rows[0]!;
          const entry = rootEntry(roots, discovered[first.idx]!.root);
          if (!entry) return;
          const relNorm = normRel(first.rel);
          const preferYear =
            extractLooseYearFromTitle(first.hint.title) ??
            extractLooseYearFromTitle(relNorm);
          const searchName = String(first.hint.title).replace(/\s+/g, " ").trim();
          if (!searchName) return;
          try {
            const tv = await tvdbResolveSeriesBest(searchName, preferYear);
            if (!tv) return;
            const pairs: { season: number; episode: number }[] = [];
            const pairKeys = new Set<string>();
            const addPair = (season: number, episode: number) => {
              const k = tvdbEpisodeLookupKey(season, episode);
              if (pairKeys.has(k)) return;
              pairKeys.add(k);
              pairs.push({ season, episode });
            };
            for (const r of rows) {
              const sn = r.hint.season;
              const en = r.hint.episode;
              if (
                sn != null &&
                en != null &&
                Number.isFinite(Number(sn)) &&
                Number.isFinite(Number(en))
              ) {
                addPair(Math.floor(Number(sn)), Math.floor(Number(en)));
                continue;
              }
              if (
                sn != null &&
                Math.floor(Number(sn)) === 0 &&
                (en == null || !Number.isFinite(Number(en)))
              ) {
                const base = path.basename(r.rel.replace(/\\/g, "/"));
                const epParse = parseTvEpisodeFileName(base);
                let titleHint =
                  typeof r.hint.episodeTitle === "string"
                    ? r.hint.episodeTitle.trim()
                    : epParse.episodeTitle.trim();
                if (
                  titleHint &&
                  (tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(titleHint) ||
                    tvEpisodeTitleLooksLikeSeasonEpisodeFilenameHeadline(
                      titleHint
                    ))
                ) {
                  titleHint = "";
                }
                if (titleHint.length >= 2) {
                  const found = await tvdbFindEpisodeByTitleInSeason(
                    tv.tvdbId,
                    0,
                    titleHint
                  );
                  if (found) {
                    addPair(0, found.episode);
                  }
                }
              }
            }
            const episodes =
              pairs.length > 0
                ? await tvdbBuildEpisodesLookupForPairs(tv.tvdbId, pairs)
                : new Map<string, TvdbEpisodeDetails>();
            let seasonPosters:
              | { season: number; posterUrl: string }[]
              | undefined;
            try {
              const extended = await tvdbLoadSeriesExtended(tv.tvdbId);
              if (extended) {
                const rows = await tvdbSeasonPosterUrlsCached(tv.tvdbId, {
                  extendedJson: extended.raw,
                });
                if (rows.length > 0) seasonPosters = rows;
              }
            } catch {
              /* season art is optional */
            }
            const bundle: CatalogTvdbEnrichPrefetch = {
              tv,
              episodes,
              seasonPosters,
            };
            for (const r of rows) {
              tvPrefetchByPath.set(normRel(r.rel), bundle);
            }
          } catch (e) {
            console.warn(
              "[Home Cinema] catalog TV batch prefetch failed:",
              gk,
              e instanceof Error ? e.message : e
            );
          }
        })
      );
    }
  }

  return { tvPrefetchByPath, musicMbByQuery };
}
