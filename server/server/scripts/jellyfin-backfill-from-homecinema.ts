/**
 * One-off migration: Home Cinema playback-progress → Jellyfin UserData.
 *
 * For every TV show with an **in-progress** episode at SxEy:
 *   1. Mark all **prior regular-season episodes** (same show, lower S/E; season ≥ 1)
 *      as **played in Home Cinema** (even if they had no progress row yet).
 *   2. Push those Played flags to Jellyfin.
 *   3. Push the in-progress resume position to Jellyfin.
 *
 * Then push remaining completed TV rows + movies to Jellyfin as-is.
 *
 * HC is updated first; Jellyfin failures do not roll back local marks.
 *
 *   npm run jellyfin:backfill -w server
 *   npm run jellyfin:backfill -w server -- --apply
 *   npm run jellyfin:backfill -w server -- --apply --show "Kevin"
 */
import "../src/env-bootstrap.js";
import { loadLibraryRoots } from "../src/library-config.js";
import {
  loadJellyfinSyncMediaPathMapsFromEnv,
  loadMediaPathMapsFromEnv,
} from "../src/media-paths.js";
import {
  jellyfinProgressPushConfigured,
  markJellyfinPlayed,
  pushJellyfinPlaybackState,
  resolveJellyfinItemIdForCatalogItem,
} from "../src/jellyfin-watch-sync.js";
import {
  readCatalogPayloadFromDisk,
  type CatalogItem,
} from "../src/library-catalog.js";
import {
  listPlaybackProgress,
  playbackProgressKey,
  putPlaybackProgress,
  type PlaybackProgressEntry,
} from "../src/playback-progress.js";

type Args = {
  apply: boolean;
  show?: string;
};

function parseArgs(argv: string[]): Args {
  const apply = argv.includes("--apply");
  const showIdx = argv.indexOf("--show");
  const show =
    showIdx >= 0 && argv[showIdx + 1] ? argv[showIdx + 1]!.trim() : undefined;
  return { apply, show };
}

function catalogKeyFor(root: number, rel: string): string {
  return playbackProgressKey(root, rel);
}

function episodeOrdinal(item: CatalogItem): number | null {
  const s = item.seasonNumber;
  const e = item.episodeNumber;
  if (s == null || e == null) return null;
  return Math.floor(Number(s)) * 100_000 + Math.floor(Number(e));
}

/** Top-level show folder from a catalog relative path. */
function showFolderFromPath(rel: string): string {
  const norm = rel.replace(/\\/g, "/").replace(/^\/+/, "");
  const i = norm.indexOf("/");
  return (i >= 0 ? norm.slice(0, i) : norm).trim().toLowerCase();
}

/** Same show: shared path folder, or tmdbId, or tvShowTitle. */
function sameShow(a: CatalogItem, b: CatalogItem): boolean {
  if (a.root !== b.root || a.category !== "tv" || b.category !== "tv") {
    return false;
  }
  const folderA = showFolderFromPath(a.path);
  const folderB = showFolderFromPath(b.path);
  if (folderA && folderB && folderA === folderB) return true;
  if (
    a.tmdbId != null &&
    b.tmdbId != null &&
    Number(a.tmdbId) === Number(b.tmdbId)
  ) {
    return true;
  }
  const titleA = (a.tvShowTitle ?? a.title ?? "").trim().toLowerCase();
  const titleB = (b.tvShowTitle ?? b.title ?? "").trim().toLowerCase();
  return Boolean(titleA && titleB && titleA === titleB);
}

/**
 * Prior binge episode: same show, season ≥ 1, and earlier than current
 * (lower season, or same season + lower episode). Season 0 specials are skipped.
 */
function isPriorRegularEpisode(
  prior: CatalogItem,
  current: CatalogItem
): boolean {
  if (!sameShow(prior, current)) return false;
  const curS = current.seasonNumber;
  const curE = current.episodeNumber;
  const s = prior.seasonNumber;
  const e = prior.episodeNumber;
  if (curS == null || curE == null || s == null || e == null) return false;
  const season = Math.floor(Number(s));
  const episode = Math.floor(Number(e));
  const curSeason = Math.floor(Number(curS));
  const curEpisode = Math.floor(Number(curE));
  if (season < 1 || curSeason < 1) return false;
  if (season < curSeason) return true;
  if (season === curSeason && episode < curEpisode) return true;
  return false;
}

async function main(): Promise<void> {
  const args = parseArgs(process.argv.slice(2));
  const dryRun = !args.apply;

  if (!jellyfinProgressPushConfigured()) {
    console.error(
      "[jellyfin:backfill] Jellyfin not configured — set JELLYFIN_SERVER_URL, JELLYFIN_API_KEY, JELLYFIN_USER_ID."
    );
    process.exit(1);
  }

  const mapsMain = loadMediaPathMapsFromEnv();
  const maps = loadJellyfinSyncMediaPathMapsFromEnv();
  if (!maps.some((m) => Boolean(m.pathPrefix))) {
    console.error(
      "[jellyfin:backfill] Set JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON (or legacy PLEX_MEDIA_PATH_MAP_SYNC_JSON) with localPath + pathPrefix rows."
    );
    process.exit(1);
  }
  const roots = loadLibraryRoots(mapsMain);
  if (!roots.length) {
    console.error(
      "[jellyfin:backfill] No library roots — configure MEDIA_PATH_MAP_* with localPath rows."
    );
    process.exit(1);
  }

  const catalog = await readCatalogPayloadFromDisk();
  const items = catalog?.items ?? [];
  if (!items.length) {
    console.error(
      "[jellyfin:backfill] Catalog is empty — run the server once to build it."
    );
    process.exit(1);
  }
  const byKey = new Map<string, CatalogItem>();
  for (const it of items) byKey.set(catalogKeyFor(it.root, it.path), it);

  const progress = await listPlaybackProgress();
  const progressByKey = new Map(
    progress.map((p) => [catalogKeyFor(p.root, p.path), p])
  );
  const filtered = args.show
    ? progress.filter((p) => {
        const it = byKey.get(catalogKeyFor(p.root, p.path));
        const label = `${it?.tvShowTitle ?? it?.title ?? ""} ${p.path}`;
        return label.toLowerCase().includes(args.show!.toLowerCase());
      })
    : progress;

  console.log(
    `[jellyfin:backfill] ${dryRun ? "DRY RUN (pass --apply to execute)" : "APPLYING"} — ${filtered.length} progress row(s)${
      args.show ? ` matching "${args.show}"` : ""
    }`
  );

  let moviesPushed = 0;
  let episodesResumePushed = 0;
  let priorEpisodesTouched = 0;
  let priorNewlyMarkedInHc = 0;
  let completedTvPushed = 0;
  let skippedUnresolved = 0;
  const pushedCompletedKeys = new Set<string>();

  const itemIdCache = new Map<string, string | null>();
  const resolveItemId = async (
    root: number,
    rel: string
  ): Promise<string | null> => {
    const k = catalogKeyFor(root, rel);
    if (itemIdCache.has(k)) return itemIdCache.get(k)!;
    const id = await resolveJellyfinItemIdForCatalogItem(
      root,
      rel,
      roots,
      maps
    );
    itemIdCache.set(k, id);
    return id;
  };

  const markPriorPlayedInHcAndJellyfin = async (
    prior: CatalogItem,
    priorProgress: PlaybackProgressEntry | undefined
  ): Promise<void> => {
    const alreadyCompletedLocally = priorProgress?.completed === true;
    console.log(
      `  [prior] S${prior.seasonNumber ?? "?"}E${prior.episodeNumber ?? "?"} ${prior.path} → ${
        alreadyCompletedLocally
          ? "ensure played in HC + push Jellyfin"
          : "mark played in HC + push Jellyfin"
      }`
    );
    priorEpisodesTouched++;
    if (dryRun) return;

    const durationSec =
      prior.durationSec != null && prior.durationSec > 0
        ? prior.durationSec
        : priorProgress?.durationSec != null && priorProgress.durationSec > 0
          ? priorProgress.durationSec
          : null;
    const positionSec =
      alreadyCompletedLocally && priorProgress
        ? priorProgress.positionSec
        : (durationSec ?? 1);

    // HC first — source of truth for this one-off.
    const row = await putPlaybackProgress({
      root: prior.root,
      path: prior.path,
      positionSec,
      durationSec,
      completed: true,
    });
    if (!alreadyCompletedLocally) priorNewlyMarkedInHc++;
    progressByKey.set(catalogKeyFor(prior.root, prior.path), row);

    try {
      const priorItemId =
        (await resolveItemId(prior.root, prior.path)) ??
        priorProgress?.jellyfinItemId ??
        null;
      if (priorItemId) {
        await markJellyfinPlayed(priorItemId);
        await putPlaybackProgress({
          root: prior.root,
          path: prior.path,
          positionSec: row.positionSec,
          durationSec: row.durationSec,
          completed: true,
          jellyfinItemId: priorItemId,
        });
        pushedCompletedKeys.add(catalogKeyFor(prior.root, prior.path));
      } else {
        skippedUnresolved++;
        console.warn(
          `    could not resolve Jellyfin item for ${prior.path} (HC already marked played)`
        );
      }
    } catch (e) {
      console.warn(
        `    Jellyfin mark-played failed for ${prior.path} (HC already marked played):`,
        e instanceof Error ? e.message : e
      );
    }
  };

  // ── Pass 1: in-progress TV → mark prior episodes in HC (+ JF), push resume ──
  const inProgress = filtered.filter((entry) => {
    const item = byKey.get(catalogKeyFor(entry.root, entry.path));
    return (
      item?.category === "tv" &&
      entry.completed !== true &&
      entry.positionSec > 0
    );
  });
  console.log(
    `[jellyfin:backfill] Pass 1 — ${inProgress.length} in-progress TV episode(s); mark prior episodes played in HC then Jellyfin`
  );

  for (const entry of inProgress) {
    const item = byKey.get(catalogKeyFor(entry.root, entry.path));
    if (!item) {
      skippedUnresolved++;
      continue;
    }
    const curOrdinal = episodeOrdinal(item);
    if (curOrdinal == null) {
      console.warn(
        `  [skip] ${item.path} — missing season/episode numbers; cannot expand priors`
      );
      continue;
    }

    const priorEpisodes = items.filter((other) =>
      isPriorRegularEpisode(other, item)
    );
    console.log(
      `  [show] ${showFolderFromPath(item.path) || item.tvShowTitle || item.title} — in progress S${item.seasonNumber}E${item.episodeNumber}; ${priorEpisodes.length} prior episode(s)`
    );

    for (const prior of priorEpisodes) {
      const priorProgress = progressByKey.get(
        catalogKeyFor(prior.root, prior.path)
      );
      await markPriorPlayedInHcAndJellyfin(prior, priorProgress);
    }

    console.log(
      `  [current] S${item.seasonNumber ?? "?"}E${item.episodeNumber ?? "?"} ${item.path} → push resume ${entry.positionSec}s`
    );
    episodesResumePushed++;
    if (!dryRun) {
      try {
        const itemId =
          (await resolveItemId(entry.root, entry.path)) ??
          entry.jellyfinItemId ??
          null;
        if (itemId) {
          await pushJellyfinPlaybackState({
            ...entry,
            jellyfinItemId: itemId,
          });
          await putPlaybackProgress({
            root: entry.root,
            path: entry.path,
            positionSec: entry.positionSec,
            durationSec: entry.durationSec,
            jellyfinItemId: itemId,
          });
        } else {
          skippedUnresolved++;
          console.warn(
            `    could not resolve Jellyfin item for ${entry.path}`
          );
        }
      } catch (e) {
        console.warn(
          `    Jellyfin resume push failed for ${entry.path}:`,
          e instanceof Error ? e.message : e
        );
      }
    }
  }

  // ── Pass 2: movies + remaining completed TV → Jellyfin ──
  console.log(
    `[jellyfin:backfill] Pass 2 — push movies + remaining completed TV to Jellyfin`
  );
  for (const entry of filtered) {
    const item = byKey.get(catalogKeyFor(entry.root, entry.path));
    if (!item) continue;

    if (item.category === "movie") {
      console.log(
        `  [movie] ${item.path} → push ${entry.completed ? "played" : `resume ${entry.positionSec}s`}`
      );
      moviesPushed++;
      if (dryRun) continue;
      try {
        const itemId =
          (await resolveItemId(entry.root, entry.path)) ??
          entry.jellyfinItemId ??
          null;
        if (itemId) {
          await pushJellyfinPlaybackState({
            ...entry,
            jellyfinItemId: itemId,
          } as PlaybackProgressEntry);
          await putPlaybackProgress({
            root: entry.root,
            path: entry.path,
            positionSec: entry.positionSec,
            durationSec: entry.durationSec,
            completed: entry.completed === true,
            jellyfinItemId: itemId,
          });
        } else {
          skippedUnresolved++;
          console.warn(
            `    could not resolve Jellyfin item for ${entry.path}`
          );
        }
      } catch (e) {
        console.warn(
          `    Jellyfin push failed for ${entry.path}:`,
          e instanceof Error ? e.message : e
        );
      }
      continue;
    }

    if (item.category === "tv" && entry.completed === true) {
      const k = catalogKeyFor(entry.root, entry.path);
      if (pushedCompletedKeys.has(k)) continue;
      console.log(
        `  [watched] S${item.seasonNumber ?? "?"}E${item.episodeNumber ?? "?"} ${item.path} → push played to Jellyfin`
      );
      completedTvPushed++;
      if (dryRun) continue;
      try {
        const itemId =
          (await resolveItemId(entry.root, entry.path)) ??
          entry.jellyfinItemId ??
          null;
        if (itemId) {
          await markJellyfinPlayed(itemId);
          await putPlaybackProgress({
            root: entry.root,
            path: entry.path,
            positionSec: entry.positionSec,
            durationSec: entry.durationSec,
            completed: true,
            jellyfinItemId: itemId,
          });
          pushedCompletedKeys.add(k);
        } else {
          skippedUnresolved++;
          console.warn(
            `    could not resolve Jellyfin item for ${entry.path}`
          );
        }
      } catch (e) {
        console.warn(
          `    Jellyfin mark-played failed for ${entry.path}:`,
          e instanceof Error ? e.message : e
        );
      }
    }
  }

  console.log(
    `[jellyfin:backfill] Done. priorEpisodesTouched=${priorEpisodesTouched} priorNewlyMarkedInHc=${priorNewlyMarkedInHc} episodeResumePushes=${episodesResumePushed} movies=${moviesPushed} completedTvPushed=${completedTvPushed} skippedUnresolved=${skippedUnresolved}`
  );
  if (dryRun) {
    console.log(
      "[jellyfin:backfill] Dry run only — re-run with --apply to write."
    );
  }
}

main().catch((e) => {
  console.error(
    "[jellyfin:backfill] Fatal:",
    e instanceof Error ? e.message : e
  );
  process.exit(1);
});
