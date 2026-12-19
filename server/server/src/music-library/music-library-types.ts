export type MusicScanPhase = "music_local" | "music_remote" | "done";

export type MusicTrackRef = {
  root: number;
  path: string;
  fileName: string;
  fileSize?: number;
};

export type MusicAlbumGroup = {
  pathAlbum: string;
  tracks: MusicTrackRef[];
};

export type MusicArtistGroup = {
  pathArtist: string;
  artistKey: string;
  albums: MusicAlbumGroup[];
};

export type MusicLocalResolveResult = {
  meta: Record<string, unknown>;
  scanError?: boolean;
};

export const MUSIC_CATALOG_SCAN_VERSION = 2;
