import {
  catalogItemFromVideoMeta,
  type CatalogItem,
} from "../library-catalog.js";
import type { LibraryStoragePool } from "../library-storage-pool.js";
import type { LibraryRootEntry } from "../library-config.js";
import { resolveMusicTrackLocal } from "./music-local-resolver.js";
import type { MusicArtistGroup } from "./music-library-types.js";

export async function passLocalForArtist(
  storage: LibraryStoragePool,
  rootsById: ReadonlyMap<number, LibraryRootEntry>,
  artist: MusicArtistGroup,
  options: { force?: boolean }
): Promise<CatalogItem[]> {
  const items: CatalogItem[] = [];
  for (const album of artist.albums) {
    for (const track of album.tracks) {
      const entry = rootsById.get(track.root);
      if (!entry) continue;
      const { meta } = await resolveMusicTrackLocal(storage, entry, track.path, {
        force: options.force,
      });
      items.push(
        catalogItemFromVideoMeta(
          track.root,
          track.path,
          track.fileName,
          "music",
          meta,
          track.fileSize
        )
      );
    }
  }
  return items;
}
