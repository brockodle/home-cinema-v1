/** Installed game row from Steam appmanifest (client sync or server scan). */
export type GameInstalledRow = {
  steamAppId: string;
  name: string;
  installDir: string;
  installPath: string;
  libraryFolder: string;
  stateFlags?: number;
};

/** IGDB-enriched metadata cached per Steam app id. */
export type GameMetadata = {
  steamAppId: string;
  title: string;
  summary?: string | null;
  genres?: string[];
  releaseDate?: string | null;
  platforms?: string[];
  companies?: string[];
  coverUrl?: string | null;
  heroUrl?: string | null;
  posterLocalKey?: string | null;
  heroLocalKey?: string | null;
  igdbId?: number | null;
  source: "igdb" | "steam_web" | "manifest";
  confidence: number;
  probedAt: string;
  /** User picked IGDB match via Fix metadata — skip auto Steam→IGDB remap. */
  manualPick?: boolean;
};

/** Persisted library entry (install + user stats + metadata probe hints). */
export type GameLibraryEntry = {
  steamAppId: string;
  name: string;
  installDir: string;
  installPath: string;
  libraryFolder: string;
  stateFlags?: number;
  installed: boolean;
  favorite: boolean;
  playCount: number;
  lastLaunchedAt?: string | null;
  metadataProbedAt?: string | null;
  metadataConfidence?: number;
  syncedAt: string;
};

/** API response row: install + merged metadata. */
export type GameLibraryItem = GameLibraryEntry & {
  title: string;
  summary?: string | null;
  genres?: string[];
  releaseDate?: string | null;
  platforms?: string[];
  companies?: string[];
  coverUrl?: string | null;
  heroUrl?: string | null;
  posterLocalKey?: string | null;
  heroLocalKey?: string | null;
  metadataSource?: string;
};

export type GamesLibraryStoreFile = {
  version: 1;
  updatedAt: string;
  entries: Record<string, GameLibraryEntry>;
};

export type GamesScanSummary = {
  librariesFound: number;
  manifestsParsed: number;
  manifestsSkipped: number;
  errors: string[];
};

export type GamesRefreshStatus = {
  busy: boolean;
  phase?: string;
  done?: number;
  total?: number;
  lastError?: string | null;
  finishedAt?: string | null;
};
