import path from "node:path";
import {
  isRealPathAlbumFolder,
  musicBrainzArtistSearchBest,
  musicBrainzFieldsFromReleaseTracklist,
  musicBrainzReleaseFrontCoverUrlCached,
  musicBrainzReleaseSearchLucene,
  pickBestReleaseForPathAlbum,
  resolveMusicFromMusicBrainzWithHints,
  type MusicBrainzTrackResolve,
} from "../musicbrainz-client.js";
import { metadataCacheGet, metadataCacheSet } from "../metadata-cache.js";
import { ensurePosterCached } from "../poster-cache.js";
import {
  refineMusicStemForLookup,
  isAudioFile,
} from "../parse-media-name.js";
import {
  carryForwardStickyMusicArtistFields,
  catalogItemFromVideoMeta,
  catalogItemKey,
  type CatalogItem,
} from "../library-catalog.js";
import { libraryMetadataCacheKey } from "../library-catalog-path.js";
import {
  isSmbMetadataUserLocked,
  attachLibraryMetaSchema,
  buildMusicCatalogEnrichmentSnapshot,
} from "../library-metadata-resolve.js";
import type { LibraryStoragePool } from "../library-storage-pool.js";
import type { LibraryRootEntry } from "../library-config.js";
import type { MusicArtistGroup } from "./music-library-types.js";
import {
  cacheAlbumFolderArtLocalKey,
  tryFindAlbumFolderArt,
} from "./music-album-art.js";
import { resolveArtistMeta } from "../artist-meta-resolve.js";
import { musicFolderFieldsFromPath } from "../library-path-hints.js";

function musicBrainzDisabled(): boolean {
  return (process.env.MUSICBRAINZ_DISABLED ?? "").trim() === "1";
}

function escLucene(s: string): string {
  return s.replace(/"/g, '\\"').slice(0, 120);
}

async function matchAlbumRelease(
  pathArtist: string,
  pathAlbum: string
): Promise<{ releaseMbid: string; releaseAligned: boolean } | null> {
  if (!isRealPathAlbumFolder(pathAlbum)) return null;
  let hits = await musicBrainzReleaseSearchLucene(
    `release:"${escLucene(pathAlbum)}" AND artist:"${escLucene(pathArtist)}"`,
    16
  );
  if (hits.length === 0) {
    hits = await musicBrainzReleaseSearchLucene(
      `release:"${escLucene(pathAlbum)}"`,
      16
    );
  }
  if (hits.length === 0) return null;
  const releases = hits.map((h) => ({
    id: h.id,
    title: h.title,
    date: h.date,
  }));
  const pick = pickBestReleaseForPathAlbum(releases, pathAlbum);
  if (!pick?.releaseMbid) return null;
  return {
    releaseMbid: pick.releaseMbid,
    releaseAligned: pick.similarity >= 0.7,
  };
}

function buildRemoteEnrichment(
  cached: Record<string, unknown> | null,
  blend: string,
  folderArtUrl: string | null,
  mbUnmatched: boolean
): Record<string, unknown> {
  return buildMusicCatalogEnrichmentSnapshot({
    embeddedTagsUsable:
      (cached?.musicEnrichment as Record<string, unknown> | undefined)?.[
        "embeddedTagsUsable"
      ] === true,
    musicBrainzConsulted: true,
    mbUnmatched,
    blend,
    folderArtUrl,
    title: cached?.title,
    artist: cached?.artist,
    album: cached?.album,
    trackNumber: cached?.trackNumber,
    genre: cached?.genre,
    posterUrl: cached?.posterUrl,
    durationSec: cached?.durationSec,
  });
}

async function readWritableCache(
  entry: LibraryRootEntry,
  rel: string
): Promise<{ cacheKey: string; cached: Record<string, unknown> } | null> {
  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  const cached = await metadataCacheGet<Record<string, unknown>>(cacheKey);
  if (cached && isSmbMetadataUserLocked(cached)) return null;
  return { cacheKey, cached: cached ?? {} };
}

export async function stampArtistMbidOnTrack(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  artistMbid: string
): Promise<void> {
  const hit = await readWritableCache(entry, rel);
  if (!hit) return;
  const { cacheKey, cached } = hit;
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  const { pathArtist, pathAlbum } = musicFolderFieldsFromPath(
    rel,
    base,
    entry.label
  );
  const folderArtist = pathArtist?.trim() || null;
  if (
    cached.musicArtistMbid === artistMbid &&
    (!folderArtist ||
      (typeof cached.pathArtist === "string" &&
        cached.pathArtist.trim() === folderArtist))
  ) {
    return;
  }
  const folderArt = await tryFindAlbumFolderArt(storage, entry, rel);
  const folderArtUrl = folderArt?.url ?? null;
  const meta: Record<string, unknown> = {
    ...cached,
    ...(folderArtist ? { pathArtist: folderArtist, artist: folderArtist } : {}),
    ...(pathAlbum?.trim() ? { pathAlbum: pathAlbum.trim() } : {}),
    musicArtistMbid: artistMbid,
    musicEnrichment: buildRemoteEnrichment(
      cached,
      typeof cached.source === "string" ? cached.source : "musicbrainz",
      folderArtUrl,
      cached.unmatched === true
    ),
  };
  attachLibraryMetaSchema(meta);
  await metadataCacheSet(cacheKey, meta);
}

async function stampReleaseOnTrack(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  releaseMbid: string,
  releaseAligned: boolean,
  artistMbid: string | null
): Promise<void> {
  const hit = await readWritableCache(entry, rel);
  if (!hit) return;
  const { cacheKey, cached } = hit;

  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  const { pathArtist, pathAlbum } = musicFolderFieldsFromPath(
    rel,
    base,
    entry.label
  );
  const folderArtist = pathArtist?.trim() || null;
  const folderArt = await tryFindAlbumFolderArt(storage, entry, rel);
  const folderArtUrl = folderArt?.url ?? null;
  let posterUrl: string | null =
    (typeof cached.posterUrl === "string" ? cached.posterUrl : null) ??
    folderArtUrl;
  let posterLocalKey =
    typeof cached.posterLocalKey === "string" ? cached.posterLocalKey : null;
  if (!posterUrl) {
    posterUrl = await musicBrainzReleaseFrontCoverUrlCached(releaseMbid);
    if (posterUrl) {
      const lk = await ensurePosterCached(posterUrl);
      if (lk) posterLocalKey = lk;
    }
  } else if (!posterLocalKey) {
    posterLocalKey = await cacheAlbumFolderArtLocalKey(storage, entry, folderArt);
  }

  const meta: Record<string, unknown> = {
    ...cached,
    ...(folderArtist ? { pathArtist: folderArtist, artist: folderArtist } : {}),
    ...(pathAlbum?.trim() ? { pathAlbum: pathAlbum.trim() } : {}),
    musicArtistMbid: artistMbid ?? cached.musicArtistMbid ?? null,
    musicReleaseMbid: releaseMbid,
    musicReleaseAligned: releaseAligned,
    posterUrl,
    source: folderArtUrl ? "folder+musicbrainz" : "musicbrainz",
    musicEnrichment: buildRemoteEnrichment(
      cached,
      folderArtUrl ? "folder+musicbrainz" : "musicbrainz",
      folderArtUrl,
      cached.unmatched === true
    ),
  };
  if (posterLocalKey) meta["posterLocalKey"] = posterLocalKey;
  attachLibraryMetaSchema(meta);
  await metadataCacheSet(cacheKey, meta);
}

async function enrichTrackRemote(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  artistMbid: string | null,
  releaseMbid: string | null,
  releaseAligned: boolean
): Promise<Record<string, unknown> | null> {
  const hit = await readWritableCache(entry, rel);
  if (!hit) return null;
  const { cacheKey, cached } = hit;

  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  if (!isAudioFile(base)) return null;

  const stemRaw = base.replace(/\.[^.]+$/, "");
  const stemForMb = refineMusicStemForLookup(stemRaw);
  const stem = stemRaw.replace(/[._]+/g, " ").trim();
  const inferred = musicFolderFieldsFromPath(rel, base, entry.label);
  const pathArtist =
    inferred.pathArtist?.trim() ||
    (typeof cached.pathArtist === "string" ? cached.pathArtist.trim() : "") ||
    null;
  const pathAlbum =
    inferred.pathAlbum?.trim() ||
    (typeof cached.pathAlbum === "string" ? cached.pathAlbum.trim() : "") ||
    null;
  const folderArtist = pathArtist?.trim() || null;

  const titleFromMeta =
    typeof cached.title === "string" ? cached.title.trim() : stem;

  const mbQueryOpts = {
    pathArtist: pathArtist ?? undefined,
    pathAlbum: pathAlbum ?? undefined,
    recordingTitle: titleFromMeta,
    tagArtist:
      typeof cached.artist === "string" ? cached.artist : undefined,
    tagRecording: titleFromMeta,
  };

  let mb: MusicBrainzTrackResolve = {
    title: titleFromMeta,
    artist: pathArtist ?? undefined,
    album: pathAlbum ?? undefined,
    posterUrl: null,
    unmatched: true,
  };

  if (cached.unmatched !== true && cached.musicRecordingMbid) {
    if (
      folderArtist &&
      (typeof cached.pathArtist !== "string" ||
        cached.pathArtist.trim() !== folderArtist ||
        (typeof cached.artist === "string" &&
          cached.artist.trim().toLowerCase() !== folderArtist.toLowerCase()))
    ) {
      const patched: Record<string, unknown> = {
        ...cached,
        pathArtist: folderArtist,
        artist: folderArtist,
        ...(pathAlbum ? { pathAlbum } : {}),
      };
      attachLibraryMetaSchema(patched);
      await metadataCacheSet(cacheKey, patched);
      return patched;
    }
    return cached;
  }

  mb = await resolveMusicFromMusicBrainzWithHints(stemForMb, rel, mbQueryOpts);

  const folderArt = await tryFindAlbumFolderArt(storage, entry, rel);
  const folderArtUrl = folderArt?.url ?? null;
  let posterUrl: string | null =
    (typeof cached.posterUrl === "string" ? cached.posterUrl : null) ??
    folderArtUrl;
  let posterLocalKey =
    (typeof cached.posterLocalKey === "string" ? cached.posterLocalKey : null) ??
    (await cacheAlbumFolderArtLocalKey(storage, entry, folderArt));

  const useRelease = releaseMbid ?? mb.releaseMbid ?? null;
  if (!posterUrl && useRelease) {
    posterUrl = await musicBrainzReleaseFrontCoverUrlCached(useRelease);
    if (posterUrl) {
      const lk = await ensurePosterCached(posterUrl);
      if (lk) posterLocalKey = lk;
    }
  }

  let trackNumber = cached.trackNumber ?? mb.trackNumber ?? null;
  let albumTitle =
    (pathAlbum?.trim() || mb.album?.trim() || "").trim() || null;
  let releaseDate =
    typeof cached.musicReleaseDate === "string"
      ? cached.musicReleaseDate
      : mb.releaseDate ?? null;
  let durationSec = cached.durationSec ?? mb.durationSec;

  if (useRelease && mb.recordingMbid) {
    try {
      const relFields = await musicBrainzFieldsFromReleaseTracklist(
        useRelease,
        mb.recordingMbid
      );
      if (relFields.trackNumber != null) trackNumber = relFields.trackNumber;
      if (relFields.albumTitle?.trim() && !pathAlbum?.trim()) {
        albumTitle = relFields.albumTitle.trim();
      }
      if (relFields.releaseDate?.trim()) releaseDate = relFields.releaseDate.trim();
      if (
        relFields.durationSec != null &&
        Number.isFinite(relFields.durationSec) &&
        relFields.durationSec > 0
      ) {
        durationSec = relFields.durationSec;
      }
    } catch {
      /* rate limit */
    }
  }

  const mbUnmatched = mb.unmatched === true;
  const resolvedArtist = folderArtist
    ? folderArtist
    : (
        mb.artist?.trim() ||
        (typeof cached.artist === "string" ? cached.artist : "") ||
        ""
      ).trim() || null;
  const resolvedArtistMbid = folderArtist
    ? artistMbid ??
      (typeof cached.musicArtistMbid === "string"
        ? cached.musicArtistMbid
        : null) ??
      null
    : artistMbid ?? mb.artistMbid ?? cached.musicArtistMbid ?? null;

  const meta: Record<string, unknown> = {
    ...cached,
    source: folderArtUrl ? "folder+musicbrainz" : "musicbrainz",
    title: mb.title?.trim() || titleFromMeta,
    artist: resolvedArtist,
    ...(folderArtist ? { pathArtist: folderArtist } : {}),
    ...(pathAlbum ? { pathAlbum } : {}),
    album: albumTitle,
    musicRecordingMbid: mb.recordingMbid ?? cached.musicRecordingMbid ?? null,
    musicArtistMbid: resolvedArtistMbid,
    musicReleaseMbid: useRelease ?? cached.musicReleaseMbid ?? null,
    musicReleaseDate: releaseDate,
    musicReleaseAligned:
      releaseAligned || mb.releaseAligned === true || cached.musicReleaseAligned === true,
    posterUrl,
    unmatched: mbUnmatched ? cached.unmatched === true : false,
    trackNumber,
    durationSec,
  };
  if (posterLocalKey) meta["posterLocalKey"] = posterLocalKey;

  meta["musicEnrichment"] = buildRemoteEnrichment(
    meta,
    String(meta["source"] ?? "musicbrainz"),
    folderArtUrl,
    mbUnmatched
  );

  attachLibraryMetaSchema(meta);
  await metadataCacheSet(cacheKey, meta);
  return meta;
}

function catalogItemFromCache(
  track: { root: number; path: string; fileName: string; fileSize?: number },
  meta: Record<string, unknown>
): CatalogItem {
  return catalogItemFromVideoMeta(
    track.root,
    track.path,
    track.fileName,
    "music",
    meta,
    track.fileSize
  );
}

/**
 * Pass 2 for one artist: MB artist portrait MBID, then albums A→Z, then tracks sequentially.
 */
export async function passRemoteForArtist(
  storage: LibraryStoragePool,
  rootsById: ReadonlyMap<number, LibraryRootEntry>,
  artist: MusicArtistGroup,
  onProgress?: (detail: string) => void,
  existingItems?: CatalogItem[]
): Promise<CatalogItem[]> {
  if (musicBrainzDisabled()) {
    return existingItems ?? [];
  }

  onProgress?.(`Artist: ${artist.pathArtist}`);
  const artistHit = await musicBrainzArtistSearchBest(artist.pathArtist);
  const artistMbid = artistHit?.id ?? null;

  if (artistMbid) {
    onProgress?.(`Portrait: ${artist.pathArtist}`);
    try {
      await resolveArtistMeta(artistMbid);
    } catch {
      /* portrait is best-effort */
    }
    for (const album of artist.albums) {
      for (const track of album.tracks) {
        const entry = rootsById.get(track.root);
        if (!entry) continue;
        await stampArtistMbidOnTrack(storage, entry, track.path, artistMbid);
      }
    }
  }

  for (const album of artist.albums) {
    onProgress?.(`Album: ${album.pathAlbum}`);
    const albumMatch = await matchAlbumRelease(
      artist.pathArtist,
      album.pathAlbum
    );
    if (albumMatch) {
      for (const track of album.tracks) {
        const entry = rootsById.get(track.root);
        if (!entry) continue;
        await stampReleaseOnTrack(
          storage,
          entry,
          track.path,
          albumMatch.releaseMbid,
          albumMatch.releaseAligned,
          artistMbid
        );
      }
    }

    for (const track of album.tracks) {
      const entry = rootsById.get(track.root);
      if (!entry) continue;
      await enrichTrackRemote(
        storage,
        entry,
        track.path,
        artistMbid,
        albumMatch?.releaseMbid ?? null,
        albumMatch?.releaseAligned ?? false
      );
    }
  }

  const items: CatalogItem[] = [];
  for (const album of artist.albums) {
    for (const track of album.tracks) {
      const entry = rootsById.get(track.root);
      if (!entry) continue;
      const cacheKey = libraryMetadataCacheKey(entry.id, track.path);
      const cached = await metadataCacheGet<Record<string, unknown>>(cacheKey);
      if (!cached) continue;
      items.push(catalogItemFromCache(track, cached));
    }
  }

  if (existingItems && existingItems.length > 0) {
    const byKey = new Map(items.map((it) => [catalogItemKey(it.root, it.path), it]));
    return existingItems.map((it) => {
      const enriched = byKey.get(catalogItemKey(it.root, it.path));
      if (!enriched) return it;
      return carryForwardStickyMusicArtistFields(it, enriched);
    });
  }

  return items;
}

/** Re-run Pass 2 for a single artist (manual re-fetch). */
export async function refetchRemoteForArtist(
  storage: LibraryStoragePool,
  rootsById: ReadonlyMap<number, LibraryRootEntry>,
  pathArtist: string,
  existingItems: CatalogItem[]
): Promise<CatalogItem[]> {
  const tracks = existingItems.filter(
    (it) => it.category === "music" && it.pathArtist === pathArtist
  );
  if (tracks.length === 0) return [];

  const albums = new Map<string, typeof tracks>();
  for (const t of tracks) {
    const al = t.pathAlbum?.trim() || "Unknown album";
    const list = albums.get(al.toLowerCase()) ?? [];
    list.push(t);
    albums.set(al.toLowerCase(), list);
  }

  const artist: MusicArtistGroup = {
    pathArtist,
    artistKey: pathArtist.trim().toLowerCase(),
    albums: [...albums.entries()].map(([, tr]) => ({
      pathAlbum: tr[0]!.pathAlbum?.trim() || "Unknown album",
      tracks: tr.map((t) => ({
        root: t.root,
        path: t.path,
        fileName: t.fileName,
        fileSize: undefined,
      })),
    })),
  };

  return passRemoteForArtist(storage, rootsById, artist, undefined, tracks);
}
