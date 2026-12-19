import {
  applyCatalogItemPatches,
  catalogItemKey,
  readCatalogPayloadFromDisk,
  type CatalogItem,
  type CatalogPayload,
} from "../library-catalog.js";
import { resolveArtistMeta } from "../artist-meta-resolve.js";
import { musicBrainzArtistSearchBest } from "../musicbrainz-client.js";
import { attachLibraryMetaSchema } from "../library-metadata-resolve.js";
import { libraryMetadataCacheKey, normalizeLibraryCatalogRelPath } from "../library-catalog-path.js";
import { musicArtistGroupingKey } from "../library-path-hints.js";
import { metadataCacheGet, metadataCacheSet } from "../metadata-cache.js";
import type { LibraryStoragePool } from "../library-storage-pool.js";
import type { LibraryRootEntry } from "../library-config.js";
import { groupMusicArtistsFromCatalogItems } from "./music-library-walker.js";

export type MusicArtistProfilesCallbacks = {
  publishStatus: (patch: {
    enrichedCount?: number | null;
    totalToEnrich?: number | null;
    musicArtistsCompleted?: number | null;
    musicCurrentArtistIndex?: number | null;
    musicCurrentArtistMbid?: string | null;
    savedCatalogRevision?: number | null;
    statusDetail?: string | null;
    currentFile?: string | null;
  }) => void;
  assertNotCancelled: () => void;
  readCatalog: () => Promise<CatalogPayload>;
};

export type MusicArtistProfilesResult = {
  artistCount: number;
  profilesFetched: number;
  mbidsStamped: number;
  catalogRevision?: number;
};

/** Persist catalog every N artists (balance incremental UI vs disk load). */
const CHECKPOINT_EVERY_N = 3;

/** Majority-vote MusicBrainz artist id from catalog rows. */
export function musicArtistMbidFromCatalogItems(
  items: CatalogItem[]
): string | null {
  const counts = new Map<string, number>();
  for (const it of items) {
    const m =
      typeof it.musicArtistMbid === "string" ? it.musicArtistMbid.trim() : "";
    if (!/^[0-9a-f-]{36}$/i.test(m)) continue;
    const k = m.toLowerCase();
    counts.set(k, (counts.get(k) ?? 0) + 1);
  }
  if (counts.size === 0) return null;
  let best: string | null = null;
  let bestN = -1;
  for (const [k, n] of counts) {
    if (n > bestN) {
      bestN = n;
      best = k;
    }
  }
  return best;
}

function catalogItemsForArtist(
  items: CatalogItem[],
  pathArtist: string
): CatalogItem[] {
  const want = musicArtistGroupingKey(pathArtist).trim().toLowerCase();
  return items.filter(
    (it) =>
      it.category === "music" &&
      musicArtistGroupingKey(it.pathArtist?.trim() || "")
        .trim()
        .toLowerCase() === want
  );
}

/** Manual MusicBrainz artist pick: Fanart portrait + MBID stamp on catalog rows. */
export async function applyMusicArtistProfilePick(
  _storage: LibraryStoragePool,
  opts: {
    pathArtist: string;
    artistMbid: string;
    paths?: string[];
  }
): Promise<{ payload: CatalogPayload; updatedItems: CatalogItem[] } | null> {
  const pathArtist = opts.pathArtist.trim();
  const artistMbid = opts.artistMbid.trim().toLowerCase();
  if (!pathArtist || !/^[0-9a-f-]{36}$/.test(artistMbid)) {
    throw new Error("bad_artist_profile_apply_input");
  }

  const existing = await readCatalogPayloadFromDisk();
  if (!existing) return null;

  let targetRows: CatalogItem[];
  const explicitPaths = (opts.paths ?? [])
    .map((p) => normalizeLibraryCatalogRelPath(p))
    .filter((p) => p.length > 0);
  if (explicitPaths.length > 0) {
    const pathSet = new Set(explicitPaths);
    targetRows = existing.items.filter(
      (it) =>
        it.category === "music" &&
        pathSet.has(normalizeLibraryCatalogRelPath(it.path))
    );
  } else {
    targetRows = catalogItemsForArtist(existing.items, pathArtist);
  }

  if (targetRows.length === 0) {
    throw new Error("no_matching_music_tracks");
  }

  let portraitKey: string | null = null;
  try {
    const meta = await resolveArtistMeta(artistMbid, { refresh: true });
    portraitKey = meta.posterLocalKey?.trim() || null;
  } catch {
    /* portrait/bio best-effort */
  }

  const patches: Array<{ root: number; path: string; item: CatalogItem }> = [];
  const updatedItems: CatalogItem[] = [];
  for (const row of targetRows) {
    const cacheKey = libraryMetadataCacheKey(row.root, row.path);
    const cached =
      (await metadataCacheGet<Record<string, unknown>>(cacheKey)) ?? {};
    const meta: Record<string, unknown> = {
      ...cached,
      musicArtistMbid: artistMbid,
      manualPick: true,
      manualPickScope: "music_artist",
    };
    attachLibraryMetaSchema(meta);
    await metadataCacheSet(cacheKey, meta);

    const next = stampMusicArtistRowProfile(row, artistMbid, portraitKey);
    updatedItems.push(next);
    if (!musicArtistRowNeedsProfileStamp(row, artistMbid, portraitKey)) {
      continue;
    }
    patches.push({
      root: row.root,
      path: row.path,
      item: next,
    });
  }

  if (patches.length === 0) {
    return { payload: existing, updatedItems };
  }
  const applied = await applyCatalogItemPatches(patches);
  if (!applied) return null;
  return { payload: applied.payload, updatedItems };
}

/** True when a catalog row needs a profiles-refresh patch. */
export function musicArtistRowNeedsProfileStamp(
  row: CatalogItem,
  artistMbid: string,
  portraitKey: string | null
): boolean {
  const wantMbid = artistMbid.toLowerCase();
  const haveMbid = (row.musicArtistMbid ?? "").trim().toLowerCase();
  const wantPortrait = portraitKey?.trim() || null;
  const havePortrait = (row.artistPortraitLocalKey ?? "").trim() || null;
  return haveMbid !== wantMbid || havePortrait !== wantPortrait;
}

/** Build patched catalog row for artist MBID + portrait cache key. */
export function stampMusicArtistRowProfile(
  row: CatalogItem,
  artistMbid: string,
  portraitKey: string | null
): CatalogItem {
  return {
    ...row,
    musicArtistMbid: artistMbid,
    artistPortraitLocalKey: portraitKey,
  };
}

/** Re-stamp portraits wiped by later catalog writes, using cached artist-meta only. */
export async function buildWipedPortraitRepairPatches(
  items: CatalogItem[]
): Promise<Array<{ root: number; path: string; item: CatalogItem }>> {
  const patches: Array<{ root: number; path: string; item: CatalogItem }> = [];
  const portraitByMbid = new Map<string, string | null>();

  for (const row of items) {
    if (row.category !== "music") continue;
    if ((row.artistPortraitLocalKey ?? "").trim()) continue;
    const mbid = (row.musicArtistMbid ?? "").trim().toLowerCase();
    if (!/^[0-9a-f-]{36}$/.test(mbid)) continue;

    if (!portraitByMbid.has(mbid)) {
      try {
        const meta = await resolveArtistMeta(mbid, { refresh: false });
        portraitByMbid.set(mbid, meta.posterLocalKey?.trim() || null);
      } catch {
        portraitByMbid.set(mbid, null);
      }
    }

    const portraitKey = portraitByMbid.get(mbid) ?? null;
    if (!portraitKey) continue;
    if (!musicArtistRowNeedsProfileStamp(row, mbid, portraitKey)) continue;
    patches.push({
      root: row.root,
      path: row.path,
      item: stampMusicArtistRowProfile(row, mbid, portraitKey),
    });
  }

  return patches;
}

async function checkpointCatalogPatches(
  pendingPatches: Array<{ root: number; path: string; item: CatalogItem }>,
  callbacks: MusicArtistProfilesCallbacks
): Promise<CatalogPayload | null> {
  if (pendingPatches.length === 0) return null;
  const applied = await applyCatalogItemPatches(pendingPatches);
  if (!applied) return null;
  callbacks.publishStatus({
    savedCatalogRevision: applied.payload.catalogRevision ?? null,
  });
  return applied.payload;
}

export async function runMusicArtistProfilesRefresh(
  _storage: LibraryStoragePool,
  _rootsById: ReadonlyMap<number, LibraryRootEntry>,
  callbacks: MusicArtistProfilesCallbacks
): Promise<MusicArtistProfilesResult> {
  const existing = await callbacks.readCatalog();
  let catalogItems = [...existing.items];
  const repairPatches = await buildWipedPortraitRepairPatches(catalogItems);
  if (repairPatches.length > 0) {
    const repaired = await checkpointCatalogPatches(repairPatches, callbacks);
    if (repaired != null) {
      catalogItems = repaired.items;
    }
  }

  const artists = groupMusicArtistsFromCatalogItems(catalogItems);
  const total = artists.length;
  let profilesFetched = 0;
  let mbidsStamped = 0;
  let pendingPatches: Array<{ root: number; path: string; item: CatalogItem }> =
    [];
  let lastCatalogRevision: number | undefined;

  callbacks.publishStatus({
    enrichedCount: 0,
    totalToEnrich: total,
    musicArtistsCompleted: 0,
    musicCurrentArtistIndex: null,
    musicCurrentArtistMbid: null,
    statusDetail:
      total > 0
        ? `Artist profiles: starting (0/${total})`
        : "No music artists in catalog",
    currentFile: null,
  });

  for (let i = 0; i < artists.length; i++) {
    callbacks.assertNotCancelled();
    const artist = artists[i]!;
    const artistIndex = i + 1;
    callbacks.publishStatus({
      enrichedCount: i,
      totalToEnrich: total,
      musicArtistsCompleted: i,
      musicCurrentArtistIndex: artistIndex,
      musicCurrentArtistMbid: null,
      statusDetail: `Artist profiles: ${artist.pathArtist} (${artistIndex}/${total})`,
      currentFile: artist.pathArtist,
    });

    const rows = catalogItemsForArtist(catalogItems, artist.pathArtist);
    let artistMbid = musicArtistMbidFromCatalogItems(rows);
    if (!artistMbid) {
      const hit = await musicBrainzArtistSearchBest(artist.pathArtist);
      artistMbid = hit?.id?.toLowerCase() ?? null;
    }

    let portraitKey: string | null = null;
    if (artistMbid) {
      callbacks.publishStatus({
        musicCurrentArtistMbid: artistMbid,
      });

      try {
        const meta = await resolveArtistMeta(artistMbid, { refresh: true });
        portraitKey = meta.posterLocalKey?.trim() || null;
        profilesFetched++;
      } catch {
        /* portrait/bio best-effort per artist */
      }

      for (const row of rows) {
        if (
          !musicArtistRowNeedsProfileStamp(row, artistMbid, portraitKey)
        ) {
          continue;
        }
        const next = stampMusicArtistRowProfile(row, artistMbid, portraitKey);
        pendingPatches.push({ root: row.root, path: row.path, item: next });
        const k = catalogItemKey(row.root, row.path);
        const at = catalogItems.findIndex(
          (it) => catalogItemKey(it.root, it.path) === k
        );
        if (at >= 0) catalogItems[at] = next;
        mbidsStamped++;
      }
    }

    callbacks.publishStatus({
      enrichedCount: artistIndex,
      totalToEnrich: total,
      musicArtistsCompleted: artistIndex,
      musicCurrentArtistIndex: artistIndex,
      musicCurrentArtistMbid: artistMbid,
      statusDetail: `Artist profiles: ${artist.pathArtist} (${artistIndex}/${total})`,
      currentFile: artist.pathArtist,
    });

    if (
      pendingPatches.length > 0 &&
      (artistIndex % CHECKPOINT_EVERY_N === 0 || artistIndex === total)
    ) {
      const payload = await checkpointCatalogPatches(pendingPatches, callbacks);
      pendingPatches = [];
      if (payload != null) {
        catalogItems = payload.items;
        lastCatalogRevision = payload.catalogRevision;
      }
    }
  }

  if (pendingPatches.length > 0) {
    const payload = await checkpointCatalogPatches(pendingPatches, callbacks);
    if (payload?.catalogRevision != null) {
      lastCatalogRevision = payload.catalogRevision;
    }
  }

  return {
    artistCount: total,
    profilesFetched,
    mbidsStamped,
    catalogRevision: lastCatalogRevision,
  };
}
