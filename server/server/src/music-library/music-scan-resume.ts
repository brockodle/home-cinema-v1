import { catalogItemKey, type CatalogItem } from "../library-catalog.js";
import type { MusicArtistGroup } from "./music-library-types.js";

function nonEmptyStr(v: unknown): string | null {
  return typeof v === "string" && v.trim().length > 0 ? v.trim() : null;
}

function musicItemsForPathArtist(
  items: CatalogItem[],
  pathArtist: string
): CatalogItem[] {
  const want = pathArtist.trim().toLowerCase();
  return items.filter(
    (it) =>
      it.category === "music" &&
      (it.pathArtist?.trim() || "").toLowerCase() === want
  );
}

/** Index music rows by folder pathArtist for O(1) resume checks during large scans. */
export function buildMusicItemsByPathArtist(
  items: CatalogItem[]
): Map<string, CatalogItem[]> {
  const byArtist = new Map<string, CatalogItem[]>();
  for (const it of items) {
    if (it.category !== "music") continue;
    const key = (it.pathArtist?.trim() || "").toLowerCase();
    if (!key) continue;
    const list = byArtist.get(key);
    if (list) list.push(it);
    else byArtist.set(key, [it]);
  }
  return byArtist;
}

function musicItemsForPathArtistIndexed(
  byArtist: ReadonlyMap<string, CatalogItem[]>,
  pathArtist: string
): CatalogItem[] {
  return byArtist.get(pathArtist.trim().toLowerCase()) ?? [];
}

function expectedTrackKeys(artist: MusicArtistGroup): Set<string> {
  const keys = new Set<string>();
  for (const album of artist.albums) {
    for (const track of album.tracks) {
      keys.add(catalogItemKey(track.root, track.path));
    }
  }
  return keys;
}

/** Pass 1 checkpoint: every discovered track is in the catalog with folder artist + title. */
export function isMusicArtistLocalPassComplete(
  catalogItems: CatalogItem[],
  artist: MusicArtistGroup
): boolean {
  const expectedKeys = expectedTrackKeys(artist);
  if (expectedKeys.size === 0) return false;

  const present = musicItemsForPathArtist(catalogItems, artist.pathArtist);
  const presentKeys = new Set(
    present.map((it) => catalogItemKey(it.root, it.path))
  );
  for (const k of expectedKeys) {
    if (!presentKeys.has(k)) return false;
  }
  return present.every(
    (it) =>
      nonEmptyStr(it.title) != null && nonEmptyStr(it.pathArtist) != null
  );
}

/** Pass 2 checkpoint: every track for the folder artist was MusicBrainz-consulted. */
export function isMusicArtistRemotePassComplete(
  catalogItems: CatalogItem[],
  artist: MusicArtistGroup
): boolean {
  if (!isMusicArtistLocalPassComplete(catalogItems, artist)) return false;
  const present = musicItemsForPathArtist(catalogItems, artist.pathArtist);
  if (present.length === 0) return false;
  return present.every(
    (it) => it.musicEnrichment?.musicBrainzConsulted === true
  );
}

export function countMusicArtistsRemotePassComplete(
  catalogItems: CatalogItem[],
  artists: readonly MusicArtistGroup[]
): number {
  const byArtist = buildMusicItemsByPathArtist(catalogItems);
  return countMusicArtistsRemotePassCompleteIndexed(byArtist, artists);
}

export function isMusicArtistRemotePassCompleteIndexed(
  byArtist: ReadonlyMap<string, CatalogItem[]>,
  artist: MusicArtistGroup
): boolean {
  if (!isMusicArtistLocalPassCompleteIndexed(byArtist, artist)) return false;
  const present = musicItemsForPathArtistIndexed(byArtist, artist.pathArtist);
  if (present.length === 0) return false;
  return present.every(
    (it) => it.musicEnrichment?.musicBrainzConsulted === true
  );
}

export function isMusicArtistLocalPassCompleteIndexed(
  byArtist: ReadonlyMap<string, CatalogItem[]>,
  artist: MusicArtistGroup
): boolean {
  const expectedKeys = expectedTrackKeys(artist);
  if (expectedKeys.size === 0) return false;

  const present = musicItemsForPathArtistIndexed(byArtist, artist.pathArtist);
  const presentKeys = new Set(
    present.map((it) => catalogItemKey(it.root, it.path))
  );
  for (const k of expectedKeys) {
    if (!presentKeys.has(k)) return false;
  }
  return present.every(
    (it) =>
      nonEmptyStr(it.title) != null && nonEmptyStr(it.pathArtist) != null
  );
}

export function countMusicArtistsRemotePassCompleteIndexed(
  byArtist: ReadonlyMap<string, CatalogItem[]>,
  artists: readonly MusicArtistGroup[]
): number {
  let n = 0;
  for (const artist of artists) {
    if (isMusicArtistRemotePassCompleteIndexed(byArtist, artist)) n++;
  }
  return n;
}
