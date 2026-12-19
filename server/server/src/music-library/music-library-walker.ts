import { musicArtistGroupingKey, strictMusicFolderFieldsFromPath } from "../library-path-hints.js";
import type { CatalogItem } from "../library-catalog.js";
import type { LibraryRootEntry } from "../library-config.js";
import type {
  MusicAlbumGroup,
  MusicArtistGroup,
  MusicTrackRef,
} from "./music-library-types.js";

export type DiscoveredMusicTrack = MusicTrackRef & {
  category: "music";
};

function artistKey(name: string): string {
  return name.trim().toLowerCase();
}

function albumKey(name: string): string {
  return name.trim().toLowerCase();
}

/**
 * Group discovered music tracks by pathArtist (merged across roots), albums A→Z.
 */
export function groupMusicTracksByArtist(
  tracks: DiscoveredMusicTrack[],
  rootsById: ReadonlyMap<number, LibraryRootEntry>
): MusicArtistGroup[] {
  const byArtist = new Map<string, { pathArtist: string; albums: Map<string, MusicAlbumGroup> }>();

  for (const t of tracks) {
    const { pathArtist, pathAlbum } = strictMusicFolderFieldsFromPath(
      t.path,
      t.fileName
    );
    const folderArtist = (pathArtist?.trim() || "Unknown artist").trim();
    const artistName = musicArtistGroupingKey(folderArtist);
    const albumName = (pathAlbum?.trim() || "Unknown album").trim();
    const aKey = artistKey(artistName);
    let artist = byArtist.get(aKey);
    if (!artist) {
      artist = { pathArtist: artistName, albums: new Map() };
      byArtist.set(aKey, artist);
    }
    const alKey = albumKey(albumName);
    let album = artist.albums.get(alKey);
    if (!album) {
      album = { pathAlbum: albumName, tracks: [] };
      artist.albums.set(alKey, album);
    }
    album.tracks.push({
      root: t.root,
      path: t.path,
      fileName: t.fileName,
      fileSize: t.fileSize,
    });
  }

  const artists: MusicArtistGroup[] = [];
  for (const [key, artist] of byArtist) {
    const albums = [...artist.albums.values()].sort((a, b) =>
      a.pathAlbum.localeCompare(b.pathAlbum, undefined, { sensitivity: "base" })
    );
    for (const al of albums) {
      al.tracks.sort((a, b) =>
        a.path.localeCompare(b.path, undefined, { sensitivity: "base" })
      );
    }
    artists.push({
      pathArtist: artist.pathArtist,
      artistKey: key,
      albums,
    });
  }

  artists.sort((a, b) =>
    a.pathArtist.localeCompare(b.pathArtist, undefined, { sensitivity: "base" })
  );
  return artists;
}

/** Group existing catalog music rows by pathArtist (for Pass 2 without NAS walk). */
export function groupMusicArtistsFromCatalogItems(
  items: CatalogItem[]
): MusicArtistGroup[] {
  const tracks: DiscoveredMusicTrack[] = items
    .filter((it) => it.category === "music")
    .map((it) => ({
      root: it.root,
      path: it.path,
      fileName: it.fileName,
      fileSize: undefined,
      category: "music" as const,
    }));
  if (tracks.length === 0) return [];
  const rootsById = new Map<number, LibraryRootEntry>();
  for (const t of tracks) {
    if (!rootsById.has(t.root)) {
      rootsById.set(t.root, { id: t.root, label: "" } as LibraryRootEntry);
    }
  }
  return groupMusicTracksByArtist(tracks, rootsById);
}
