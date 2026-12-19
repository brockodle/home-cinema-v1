import { metadataCacheDelete } from "../metadata-cache.js";
import type { LibraryStoragePool } from "../library-storage-pool.js";
import type { LibraryRootEntry } from "../library-config.js";
import { runWithMetadataExternalFetchAllowed } from "../metadata-external-fetch-gate.js";
import {
  carryForwardStickyMusicArtistFields,
  catalogItemFromVideoMeta,
  catalogItemKey,
  type CatalogBuildStatus,
  type CatalogItem,
  type CatalogMetaPatch,
  type CatalogPayload,
} from "../library-catalog.js";
import { libraryMetadataCacheKey } from "../library-catalog-path.js";
import { passLocalForArtist } from "./music-pass-local.js";
import { passRemoteForArtist } from "./music-pass-remote.js";
import {
  groupMusicArtistsFromCatalogItems,
  groupMusicTracksByArtist,
  type DiscoveredMusicTrack,
} from "./music-library-walker.js";
import { MUSIC_CATALOG_SCAN_VERSION } from "./music-library-types.js";
import {
  buildMusicItemsByPathArtist,
  countMusicArtistsRemotePassCompleteIndexed,
  isMusicArtistLocalPassComplete,
  isMusicArtistLocalPassCompleteIndexed,
  isMusicArtistRemotePassCompleteIndexed,
} from "./music-scan-resume.js";

export type MusicScanMode = "full" | "local" | "remote" | "smart";

export type MusicScanCallbacks = {
  publishStatus: (patch: Partial<CatalogBuildStatus>) => void;
  assertNotCancelled: () => void;
  readCatalog: () => Promise<CatalogPayload>;
  persistCatalog: (
    items: CatalogItem[],
    scanWarnings: string[],
    catalogRevision: number,
    metaPatch?: CatalogMetaPatch
  ) => Promise<void>;
  onArtistCheckpoint: (revision: number) => void;
  readMusicLocalPassComplete: () => Promise<boolean>;
};

export type MusicScanInput = {
  storage: LibraryStoragePool;
  roots: LibraryRootEntry[];
  /** Tracks from NAS walk — required for `local` / `full` when not loading from catalog. */
  musicTracks?: DiscoveredMusicTrack[];
  scanWarnings: string[];
  mode?: MusicScanMode;
  /** Purge all music rows + metadata cache before Pass 1 (`full` only). */
  forcePurge?: boolean;
  /** Limit Pass 1/2 to these catalog item keys (`root:path`). */
  scopeItemKeys?: ReadonlySet<string>;
  /** Limit Pass 1/2 to these pathArtist values (case-insensitive). */
  scopePathArtists?: ReadonlySet<string>;
};

export type MusicScanResult = {
  itemCount: number;
  artistCount: number;
  catalogRevision: number;
  pass1Completed?: boolean;
};

const PASS2_CHECKPOINT_EVERY_N_ARTISTS = 5;
const PASS2_CHECKPOINT_MIN_MS = 30_000;

function purgeMusicFromCatalog(items: CatalogItem[]): CatalogItem[] {
  return items.filter((it) => it.category !== "music");
}

async function purgeMusicMetadataCache(removed: CatalogItem[]): Promise<void> {
  for (const it of removed) {
    await metadataCacheDelete(libraryMetadataCacheKey(it.root, it.path));
  }
}

function replaceArtistMusicItems(
  existing: CatalogItem[],
  pathArtist: string,
  newItems: CatalogItem[]
): CatalogItem[] {
  const oldByKey = new Map(
    existing
      .filter(
        (it) =>
          it.category === "music" &&
          (it.pathArtist?.trim() || "") === pathArtist
      )
      .map((it) => [catalogItemKey(it.root, it.path), it])
  );
  const mergedNew = newItems.map((it) => {
    const old = oldByKey.get(catalogItemKey(it.root, it.path));
    return old ? carryForwardStickyMusicArtistFields(old, it) : it;
  });
  const withoutArtist = existing.filter(
    (it) =>
      it.category !== "music" || (it.pathArtist?.trim() || "") !== pathArtist
  );
  return [...withoutArtist, ...mergedNew];
}

function filterArtistsByScope(
  artists: ReturnType<typeof groupMusicTracksByArtist>,
  scopePathArtists?: ReadonlySet<string>,
  scopeItemKeys?: ReadonlySet<string>
): ReturnType<typeof groupMusicTracksByArtist> {
  let filtered = artists;
  if (scopePathArtists && scopePathArtists.size > 0) {
    const wanted = new Set(
      [...scopePathArtists].map((a) => a.trim().toLowerCase())
    );
    filtered = filtered.filter((a) =>
      wanted.has(a.pathArtist.trim().toLowerCase())
    );
  }
  if (scopeItemKeys && scopeItemKeys.size > 0) {
    filtered = filtered
      .map((artist) => ({
        ...artist,
        albums: artist.albums
          .map((al) => ({
            ...al,
            tracks: al.tracks.filter((t) =>
              scopeItemKeys.has(catalogItemKey(t.root, t.path))
            ),
          }))
          .filter((al) => al.tracks.length > 0),
      }))
      .filter((a) => a.albums.length > 0);
  }
  return filtered;
}

async function resolveScanPlan(
  input: MusicScanInput,
  cb: MusicScanCallbacks
): Promise<{ runLocal: boolean; runRemote: boolean; purge: boolean }> {
  const mode = input.mode ?? "smart";
  if (mode === "local") {
    return { runLocal: true, runRemote: false, purge: false };
  }
  if (mode === "remote") {
    return { runLocal: false, runRemote: true, purge: false };
  }
  if (mode === "full") {
    return {
      runLocal: true,
      runRemote: true,
      purge: input.forcePurge === true,
    };
  }
  const passComplete = await cb.readMusicLocalPassComplete();
  if (!passComplete) {
    return { runLocal: true, runRemote: true, purge: false };
  }
  return { runLocal: false, runRemote: true, purge: false };
}

function catalogItemsToDiscoveredTracks(
  items: CatalogItem[]
): DiscoveredMusicTrack[] {
  return items
    .filter((it) => it.category === "music")
    .map((it) => ({
      root: it.root,
      path: it.path,
      fileName: it.fileName,
      fileSize: undefined,
      category: "music" as const,
    }));
}

/**
 * Music library scan: Pass 1 local (optional), Pass 2 MusicBrainz (optional).
 * `smart` mode runs Pass 1 then Pass 2 on first refresh; later refreshes are Pass 2 only.
 */
export async function executeMusicLibraryScan(
  input: MusicScanInput,
  cb: MusicScanCallbacks
): Promise<MusicScanResult> {
  const {
    storage,
    roots,
    musicTracks,
    scanWarnings,
    scopeItemKeys,
    scopePathArtists,
  } = input;
  const rootsById = new Map(roots.map((r) => [r.id, r]));
  const plan = await resolveScanPlan(input, cb);

  const existing = await cb.readCatalog();
  const removedMusic = existing.items.filter((it) => it.category === "music");

  if (plan.purge) {
    await purgeMusicMetadataCache(removedMusic);
  }

  let checkpointItems = plan.purge
    ? purgeMusicFromCatalog(existing.items)
    : [...existing.items];
  let catalogRevision = (existing.catalogRevision ?? 0) + 1;
  let byArtist = buildMusicItemsByPathArtist(checkpointItems);

  let artists = groupMusicTracksByArtist(
    musicTracks ?? catalogItemsToDiscoveredTracks(existing.items),
    rootsById
  );
  artists = filterArtistsByScope(artists, scopePathArtists, scopeItemKeys);

  if (plan.runRemote && !plan.runLocal && artists.length === 0) {
    artists = filterArtistsByScope(
      groupMusicArtistsFromCatalogItems(existing.items),
      scopePathArtists,
      scopeItemKeys
    );
  }

  const totalArtists = artists.length;
  let pass1Completed = false;

  if (plan.runLocal) {
    cb.publishStatus({
      running: true,
      phase: "music_local",
      categoryRefresh: "music",
      discoveredCount: musicTracks?.length ?? totalArtists,
      enrichedCount: 0,
      totalToEnrich: totalArtists,
      musicCurrentArtistIndex: 0,
      musicArtistsCompleted: 0,
      statusDetail: `Music scan v${MUSIC_CATALOG_SCAN_VERSION}: Pass 1 (local) — ${totalArtists} artist(s)`,
      musicSubPhase: null,
      subEnrichedCount: null,
      subTotalToEnrich: null,
      musicAlbumIndex: null,
      musicAlbumTotal: null,
      musicCurrentArtistMbid: null,
      savedCatalogRevision: null,
      error: null,
    });

    for (let i = 0; i < artists.length; i++) {
      cb.assertNotCancelled();
      const artist = artists[i]!;
      const artistIndex = i + 1;

      if (
        !plan.purge &&
        isMusicArtistLocalPassCompleteIndexed(byArtist, artist)
      ) {
        cb.publishStatus({
          phase: "music_local",
          musicCurrentArtistIndex: artistIndex,
          enrichedCount: artistIndex,
          statusDetail: `Pass 1: ${artist.pathArtist} (${artistIndex}/${totalArtists}) — already complete`,
          currentFile: artist.pathArtist,
        });
        continue;
      }

      console.log(
        `[Home Cinema] Music scan: Pass 1 artist ${artistIndex}/${totalArtists} — ${artist.pathArtist}`
      );
      cb.publishStatus({
        phase: "music_local",
        musicCurrentArtistIndex: artistIndex,
        enrichedCount: artistIndex,
        statusDetail: `Pass 1: ${artist.pathArtist} (${artistIndex}/${totalArtists})`,
        currentFile: artist.pathArtist,
      });

      const localItems = await passLocalForArtist(storage, rootsById, artist, {
        force: plan.purge,
      });
      checkpointItems = replaceArtistMusicItems(
        checkpointItems,
        artist.pathArtist,
        localItems
      );
      byArtist = buildMusicItemsByPathArtist(checkpointItems);
      await cb.persistCatalog(checkpointItems, scanWarnings, catalogRevision);
      cb.onArtistCheckpoint(catalogRevision);
      cb.publishStatus({ savedCatalogRevision: catalogRevision });
      catalogRevision++;
    }

    const allLocalComplete = artists.every((a) =>
      isMusicArtistLocalPassComplete(checkpointItems, a)
    );
    if (allLocalComplete) {
      pass1Completed = true;
      await cb.persistCatalog(checkpointItems, scanWarnings, catalogRevision - 1, {
        musicLocalPassComplete: true,
        musicLibraryScanVersion: MUSIC_CATALOG_SCAN_VERSION,
      });
    }

    cb.publishStatus({
      phase: "music_local",
      enrichedCount: totalArtists,
      musicCurrentArtistIndex: totalArtists,
      statusDetail: `Pass 1 complete — ${totalArtists} artist(s)`,
      currentFile: null,
      currentPath: null,
    });
  }

  const mbDisabled = (process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1";
  if (plan.runRemote && !mbDisabled && totalArtists > 0) {
    const remoteCompletedInitially = countMusicArtistsRemotePassCompleteIndexed(
      byArtist,
      artists
    );
    console.log(
      `[Home Cinema] Music scan: Pass 2 starting — ${totalArtists} artist(s), ${remoteCompletedInitially} already complete`
    );
    cb.publishStatus({
      phase: "music_remote",
      enrichedCount: remoteCompletedInitially,
      totalToEnrich: totalArtists,
      musicArtistsCompleted: remoteCompletedInitially,
      musicCurrentArtistIndex: remoteCompletedInitially,
      statusDetail:
        remoteCompletedInitially > 0
          ? `Pass 2: resuming MusicBrainz enrichment — ${remoteCompletedInitially}/${totalArtists} artist(s) already complete`
          : `Pass 2: MusicBrainz enrichment — ${totalArtists} artist(s)`,
    });

    let pass2ArtistsSinceCheckpoint = 0;
    let pass2LastCheckpointAt = 0;
    let pass2CheckpointDirty = false;

    const flushPass2Checkpoint = async (force: boolean) => {
      if (!pass2CheckpointDirty) return;
      const now = Date.now();
      if (
        !force &&
        pass2ArtistsSinceCheckpoint < PASS2_CHECKPOINT_EVERY_N_ARTISTS &&
        now - pass2LastCheckpointAt < PASS2_CHECKPOINT_MIN_MS
      ) {
        return;
      }
      await cb.persistCatalog(checkpointItems, scanWarnings, catalogRevision);
      cb.onArtistCheckpoint(catalogRevision);
      const remoteDone = countMusicArtistsRemotePassCompleteIndexed(
        byArtist,
        artists
      );
      cb.publishStatus({
        savedCatalogRevision: catalogRevision,
        enrichedCount: remoteDone,
        musicArtistsCompleted: remoteDone,
      });
      catalogRevision++;
      pass2CheckpointDirty = false;
      pass2ArtistsSinceCheckpoint = 0;
      pass2LastCheckpointAt = now;
    };

    await runWithMetadataExternalFetchAllowed(async () => {
      const ALREADY_COMPLETE_STATUS_EVERY = 50;

      if (remoteCompletedInitially >= totalArtists) {
        cb.publishStatus({
          phase: "music_remote",
          enrichedCount: totalArtists,
          totalToEnrich: totalArtists,
          musicArtistsCompleted: totalArtists,
          musicCurrentArtistIndex: totalArtists,
          statusDetail: `Pass 2 complete — ${totalArtists}/${totalArtists} artist(s) already enriched`,
          currentFile: null,
        });
      } else {
      for (let i = 0; i < artists.length; i++) {
        cb.assertNotCancelled();
        const artist = artists[i]!;
        const artistIndex = i + 1;
        const isLastArtist = i === artists.length - 1;

        if (
          !plan.purge &&
          isMusicArtistRemotePassCompleteIndexed(byArtist, artist)
        ) {
          const remoteDone = countMusicArtistsRemotePassCompleteIndexed(
            byArtist,
            artists
          );
          if (
            isLastArtist ||
            artistIndex % ALREADY_COMPLETE_STATUS_EVERY === 0
          ) {
            cb.publishStatus({
              phase: "music_remote",
              musicCurrentArtistIndex: artistIndex,
              enrichedCount: remoteDone,
              musicArtistsCompleted: remoteDone,
              statusDetail: `Pass 2: ${artist.pathArtist} (${artistIndex}/${totalArtists}) — already complete`,
              currentFile: artist.pathArtist,
            });
          }
          continue;
        }

        console.log(
          `[Home Cinema] Music scan: Pass 2 artist ${artistIndex}/${totalArtists} — ${artist.pathArtist}`
        );
        cb.publishStatus({
          phase: "music_remote",
          musicCurrentArtistIndex: artistIndex,
          enrichedCount: countMusicArtistsRemotePassCompleteIndexed(
            byArtist,
            artists
          ),
          statusDetail: `Pass 2: ${artist.pathArtist} (${artistIndex}/${totalArtists})`,
          currentFile: artist.pathArtist,
        });

        const localItems = checkpointItems.filter(
          (it) =>
            it.category === "music" &&
            (it.pathArtist?.trim() || "").toLowerCase() ===
              artist.pathArtist.trim().toLowerCase()
        );

        const remoteItems = await passRemoteForArtist(
          storage,
          rootsById,
          artist,
          (detail) => {
            cb.publishStatus({ statusDetail: detail });
          },
          localItems
        );

        if (remoteItems.length > 0) {
          checkpointItems = replaceArtistMusicItems(
            checkpointItems,
            artist.pathArtist,
            remoteItems
          );
          byArtist = buildMusicItemsByPathArtist(checkpointItems);
          pass2CheckpointDirty = true;
          pass2ArtistsSinceCheckpoint++;
          await flushPass2Checkpoint(isLastArtist);
        } else {
          const remoteDone = countMusicArtistsRemotePassCompleteIndexed(
            byArtist,
            artists
          );
          cb.publishStatus({
            enrichedCount: remoteDone,
            musicArtistsCompleted: remoteDone,
          });
        }
      }
      }
      await flushPass2Checkpoint(true);
    });
  }

  const musicCount = checkpointItems.filter((it) => it.category === "music").length;
  return {
    itemCount: musicCount,
    artistCount: totalArtists,
    catalogRevision: catalogRevision - 1,
    pass1Completed,
  };
}

/** Build catalog items from local-only resolve (incremental / reconcile). */
export async function musicItemsFromLocalResolve(
  storage: LibraryStoragePool,
  rootsById: ReadonlyMap<number, LibraryRootEntry>,
  tracks: DiscoveredMusicTrack[]
): Promise<CatalogItem[]> {
  const artists = groupMusicTracksByArtist(tracks, rootsById);
  const items: CatalogItem[] = [];
  for (const artist of artists) {
    items.push(
      ...(await passLocalForArtist(storage, rootsById, artist, { force: false }))
    );
  }
  return items;
}

/** Scoped Pass 2 for artists affected by incremental reconcile. */
export async function executeScopedMusicRemotePass(
  input: Omit<MusicScanInput, "mode" | "musicTracks"> & {
    pathArtists: string[];
  },
  cb: MusicScanCallbacks
): Promise<MusicScanResult> {
  const scopePathArtists = new Set(
    input.pathArtists.map((a) => a.trim().toLowerCase())
  );
  return executeMusicLibraryScan(
    {
      ...input,
      mode: "remote",
      scopePathArtists,
    },
    cb
  );
}
