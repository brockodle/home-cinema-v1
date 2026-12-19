import path from "node:path";
import { musicFolderFieldsFromPath } from "../library-path-hints.js";
import {
  inferLooseMusicTrackNumberFromStem,
  isAudioFile,
  refineMusicStemForLookup,
} from "../parse-media-name.js";
import {
  embeddedTagsLookUsable,
  tryProbeEmbeddedAudioTagsAsync,
} from "../audio-tags-ffprobe.js";
import { metadataCacheGet, metadataCacheSet } from "../metadata-cache.js";
import { tryProbeDurationForVideoMeta } from "../metadata-asset-hydrate.js";
import { tmdbImageUrl } from "../tmdb-client.js";
import type { LibraryStoragePool } from "../library-storage-pool.js";
import type { LibraryRootEntry } from "../library-config.js";
import { libraryPathToTargetEntry } from "../library-entry-path.js";
import { libraryMetadataCacheKey } from "../library-catalog-path.js";
import {
  attachLibraryMetaSchema,
  buildMusicCatalogEnrichmentSnapshot,
  isSmbMetadataUserLocked,
} from "../library-metadata-resolve.js";
import {
  cacheAlbumFolderArtLocalKey,
  tryFindAlbumFolderArt,
} from "./music-album-art.js";
import { tryExtractEmbeddedCoverLocalKey } from "./music-embedded-art.js";
import type { MusicLocalResolveResult } from "./music-library-types.js";

export type MusicLocalResolveOptions = {
  /** When true, skip cache read (full rescan). */
  force?: boolean;
};

/**
 * Pass 1: local-only metadata (embedded tags, folder art, path layout, filename).
 * No MusicBrainz HTTP.
 */
export async function resolveMusicTrackLocal(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  options: MusicLocalResolveOptions = {}
): Promise<MusicLocalResolveResult> {
  const cacheKey = libraryMetadataCacheKey(entry.id, rel);
  const base = path.basename(rel.replace(/[/\\]/g, "/"));
  if (!isAudioFile(base)) {
    throw new Error("resolveMusicTrackLocal: not an audio file");
  }

  const folderFields = () =>
    musicFolderFieldsFromPath(rel, base, entry.label);

  if (!options.force) {
    const cached = await metadataCacheGet<Record<string, unknown>>(cacheKey);
    if (cached && !isSmbMetadataUserLocked(cached)) {
      const { pathArtist, pathAlbum } = folderFields();
      const folderArtist = pathArtist?.trim() || null;
      const folderAlbum = pathAlbum?.trim() || null;
      const cachedArtist =
        typeof cached.pathArtist === "string" ? cached.pathArtist.trim() : "";
      const cachedAlbum =
        typeof cached.pathAlbum === "string" ? cached.pathAlbum.trim() : "";
      const needsPathArtist = Boolean(folderArtist && cachedArtist !== folderArtist);
      const needsPathAlbum = Boolean(folderAlbum && cachedAlbum !== folderAlbum);
      const needsArtist =
        Boolean(folderArtist) &&
        (typeof cached.artist !== "string" ||
          cached.artist.trim().toLowerCase() !== folderArtist!.toLowerCase());
      if (needsPathArtist || needsPathAlbum || needsArtist) {
        const patched: Record<string, unknown> = { ...cached };
        if (folderArtist) patched.pathArtist = folderArtist;
        if (folderAlbum) patched.pathAlbum = folderAlbum;
        if (folderArtist && needsArtist) patched.artist = folderArtist;
        attachLibraryMetaSchema(patched);
        await metadataCacheSet(cacheKey, patched);
        return { meta: patched };
      }
      return { meta: cached };
    }
  }

  let size: number | null = null;
  let scanError = false;
  try {
    size = (await storage.stat(libraryPathToTargetEntry(entry, rel))).size;
  } catch {
    size = null;
    scanError = true;
  }

  const stemRaw = base.replace(/\.[^.]+$/, "");
  const stemForMb = refineMusicStemForLookup(stemRaw);
  const stem = stemRaw.replace(/[._]+/g, " ").trim();
  const { pathArtist, pathAlbum } = folderFields();

  const trackNumMatch =
    /^\s*(\d{1,3})\s*[-–—.)_: ]\s*(.+?)\s*$/i.exec(stem) ??
    /^\s*(\d{1,3})\s+(.+?)\s*$/i.exec(stem);
  const trackNumberFromStem =
    trackNumMatch && Number.isFinite(Number(trackNumMatch[1]))
      ? Math.floor(Number(trackNumMatch[1]))
      : null;
  const titleFromStem = (trackNumMatch?.[2] ?? stemForMb ?? stem ?? base).trim();
  const looseTn = inferLooseMusicTrackNumberFromStem(stemRaw);

  const tags = await tryProbeEmbeddedAudioTagsAsync(entry.id, rel);
  const tagsUsable = tags != null && embeddedTagsLookUsable(tags);

  const folderArtist = pathArtist?.trim() || null;
  let displayArtist = folderArtist;
  let displayAlbum = pathAlbum?.trim() || null;
  if (tagsUsable) {
    const tagArtist =
      tags!.albumArtist?.trim() || tags!.artist?.trim() || null;
    const tagAlbum = tags!.album?.trim() || null;
    if (tagAlbum) displayAlbum = tagAlbum;
    if (tagArtist && !folderArtist) {
      displayArtist = tagArtist;
    }
  }

  let displayTitle = tags?.title?.trim() || titleFromStem;
  if (!tags?.title?.trim() && looseTn != null) {
    const seg = stemRaw.replace(/[._]+/g, " ").split(/\s*[-–—]\s+/);
    const lastSeg = seg[seg.length - 1]?.trim() ?? "";
    const shortTitle = lastSeg.replace(/^\d{1,3}\s*[-–—.)_: ]?\s*/i, "").trim();
    if (shortTitle.length >= 1) displayTitle = shortTitle;
  }

  const trackNumber =
    (tags?.trackNumber != null && tags.trackNumber > 0
      ? tags.trackNumber
      : null) ??
    trackNumberFromStem ??
    looseTn;

  const folderArt = await tryFindAlbumFolderArt(storage, entry, rel);
  const folderArtUrl = folderArt?.url ?? null;
  let posterLocalKey = await cacheAlbumFolderArtLocalKey(
    storage,
    entry,
    folderArt
  );
  let posterUrl: string | null = folderArtUrl;

  if (!posterLocalKey) {
    const embeddedKey = await tryExtractEmbeddedCoverLocalKey(entry.id, rel);
    if (embeddedKey) {
      posterLocalKey = embeddedKey;
      posterUrl = folderArtUrl;
    }
  }

  const genre = tags?.genre?.trim() || null;
  const ext = base.includes(".") ? base.split(".").pop()!.toLowerCase() : null;

  const hasUsable =
    Boolean(displayTitle?.trim()) ||
    Boolean(displayArtist) ||
    Boolean(displayAlbum) ||
    tagsUsable;

  let source: string;
  if (tagsUsable && folderArtUrl) source = "tags+folder";
  else if (tagsUsable) source = "tags";
  else if (folderArtUrl) source = "path+folder";
  else if (pathArtist || pathAlbum) source = "path";
  else source = "local";

  const meta: Record<string, unknown> = {
    source,
    kind: "music",
    title: displayTitle || stemForMb || stem || "Unknown track",
    artist: displayArtist,
    album: displayAlbum,
    pathArtist: pathArtist ?? null,
    pathAlbum: pathAlbum ?? null,
    genre,
    trackNumber,
    fileExtension: ext,
    overview: null,
    posterUrl,
    unmatched: !hasUsable,
    smbRoot: entry.id,
    smbPath: rel,
    posterThumb: posterUrl ?? tmdbImageUrl(null),
    size,
    musicRecordingMbid: null,
    musicArtistMbid: null,
    musicReleaseMbid: null,
    musicReleaseDate: null,
    musicReleaseAligned: false,
  };
  if (posterLocalKey) meta["posterLocalKey"] = posterLocalKey;

  try {
    await tryProbeDurationForVideoMeta(meta, entry, rel, base);
  } catch {
    scanError = true;
  }

  meta["musicEnrichment"] = buildMusicCatalogEnrichmentSnapshot({
    embeddedTagsUsable: tagsUsable,
    musicBrainzConsulted: false,
    mbUnmatched: true,
    blend: source,
    folderArtUrl,
    title: meta["title"],
    artist: meta["artist"],
    album: meta["album"],
    trackNumber: meta["trackNumber"],
    genre: meta["genre"],
    posterUrl: meta["posterUrl"],
    durationSec: meta["durationSec"],
  });

  attachLibraryMetaSchema(meta);
  await metadataCacheSet(cacheKey, meta);
  return { meta, scanError: scanError || undefined };
}
