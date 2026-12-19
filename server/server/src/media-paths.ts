
import { sshLibraryConfigured } from "./ssh-library-env.js";

/** When set on a map row, catalog/metadata treat all files under this root as this kind (TMDB vs TVDB heuristics). */
export type LibraryCategoryHint = "movie" | "tv" | "music" | "music_video";
/** @deprecated Use [LibraryCategoryHint]. */
export type SmbLibraryCategoryHint = LibraryCategoryHint;

export type MediaPathMapEntry = {
  /**
   * Optional prefix for matching `GET /api/file?file=…` when the client sends a
   * NAS/local absolute path. Omit for library-only rows.
   */
  pathPrefix?: string;
  /**
   * UNC or `smb://host/share/…` library root. Omit when [localPath] is set.
   */
  smb?: string;
  /**
   * Absolute local directory (server-on-NAS). Omit when [smb] is set.
   */
  localPath?: string;
  /** UI label only (e.g. `"Movies"` → shown as `syno1 › Movies`); not a path on disk. */
  libraryLabel?: string;
  libraryCategory?: SmbLibraryCategoryHint;
};

export type ResolvedSmbPath = {
  /** Hostname or IP, for SMB client connection. */
  host: string;
  /** Share name (no slashes). */
  share: string;
  /** Path within share, POSIX-style with leading slash. */
  path: string;
};

export type ResolvedLibraryPath =
  | { backend: "local"; absolutePath: string }
  | { backend: "ssh"; remotePath: string };

function normalizePathPrefix(p: string): string {
  if (!p) return "/";
  const s = p.replace(/\\/g, "/");
  return s.endsWith("/") ? s : `${s}/`;
}

function normalizeLocalPathBase(p: string): string {
  const s = p.trim().replace(/\\/g, "/");
  return s.endsWith("/") ? s.slice(0, -1) : s;
}

function normalizeSmbBase(s: string): string {
  const trimmed = s.trim();
  if (trimmed.startsWith("smb://")) return trimmed.endsWith("/") ? trimmed : `${trimmed}/`;
  const unc = trimmed.replace(/\//g, "\\");
  return unc.endsWith("\\") ? unc : `${unc}\\`;
}

/** Why `loadLibraryRoots` can be empty while `MEDIA_PATH_MAP_JSON` is set. */
export type MediaPathMapJsonRoleStats = {
  jsonConfigured: boolean;
  /** Object rows in the JSON array. */
  objectRowCount: number;
  /** Rows with a non-empty `smb` field. */
  rowsWithSmbUrl: number;
  /** Rows with `localPath` but no `smb`. */
  rowsLocalPathOnly: number;
};

/**
 * Best-effort counts for `/api/health` and startup warnings. Never throws (invalid JSON → zeros + jsonConfigured true).
 */
export function mediaPathMapJsonRoleStats(
  raw: string | undefined
): MediaPathMapJsonRoleStats {
  const empty: MediaPathMapJsonRoleStats = {
    jsonConfigured: false,
    objectRowCount: 0,
    rowsWithSmbUrl: 0,
    rowsLocalPathOnly: 0,
  };
  if (!raw?.trim()) return empty;
  let v: unknown;
  try {
    v = JSON.parse(raw);
  } catch {
    return { jsonConfigured: true, objectRowCount: 0, rowsWithSmbUrl: 0, rowsLocalPathOnly: 0 };
  }
  if (!Array.isArray(v)) {
    return { jsonConfigured: true, objectRowCount: 0, rowsWithSmbUrl: 0, rowsLocalPathOnly: 0 };
  }
  let objectRowCount = 0;
  let rowsWithSmbUrl = 0;
  let rowsLocalPathOnly = 0;
  for (const row of v) {
    if (!row || typeof row !== "object") continue;
    objectRowCount++;
    const smbRaw = (row as { smb?: unknown }).smb;
    const hasSmb = typeof smbRaw === "string" && smbRaw.trim().length > 0;
    const lpRaw = (row as { localPath?: unknown }).localPath;
    const hasLp = typeof lpRaw === "string" && lpRaw.trim().length > 0;
    if (hasSmb) rowsWithSmbUrl++;
    else if (hasLp) rowsLocalPathOnly++;
  }
  return {
    jsonConfigured: true,
    objectRowCount,
    rowsWithSmbUrl,
    rowsLocalPathOnly,
  };
}

function parseLibraryCategory(raw: unknown): SmbLibraryCategoryHint | undefined {
  return raw === "movie" ||
    raw === "tv" ||
    raw === "music" ||
    raw === "music_video"
    ? raw
    : undefined;
}

function pushMapRow(
  out: MediaPathMapEntry[],
  row: Record<string, unknown>
): void {
  const smbRaw = row.smb;
  const lpRaw = row.localPath;
  const hasSmb = typeof smbRaw === "string" && smbRaw.trim().length > 0;
  const hasLp = typeof lpRaw === "string" && lpRaw.trim().length > 0;
  if (!hasSmb && !hasLp) return;

  const prefixRaw = row.pathPrefix ?? row.plexPrefix;
  const pathPrefix =
    typeof prefixRaw === "string" && prefixRaw.trim()
      ? normalizePathPrefix(prefixRaw)
      : undefined;
  const libraryLabelRaw = row.libraryLabel;
  const libraryLabel =
    typeof libraryLabelRaw === "string" && libraryLabelRaw.trim()
      ? libraryLabelRaw.trim()
      : undefined;
  const libraryCategory = parseLibraryCategory(row.libraryCategory);

  out.push({
    ...(pathPrefix ? { pathPrefix } : {}),
    ...(hasSmb ? { smb: normalizeSmbBase(smbRaw as string) } : {}),
    ...(hasLp ? { localPath: normalizeLocalPathBase(lpRaw as string) } : {}),
    ...(libraryLabel ? { libraryLabel } : {}),
    ...(libraryCategory ? { libraryCategory } : {}),
  });
}

/**
 * Each object needs **`smb`** and/or **`localPath`**. Optional **`pathPrefix`** maps paths
 * for `/api/file` and Plex sync. Legacy **`plexPrefix`** is an alias for `pathPrefix`.
 */
export function parseMediaPathMapJson(raw: string | undefined): MediaPathMapEntry[] {
  if (!raw) return [];
  let v: unknown;
  try {
    v = JSON.parse(raw);
  } catch (e) {
    throw new Error(
      `MEDIA_PATH_MAP_JSON must be valid JSON: ${
        e instanceof Error ? e.message : String(e)
      }`
    );
  }
  if (!Array.isArray(v)) {
    throw new Error("MEDIA_PATH_MAP_JSON must be a JSON array.");
  }
  const out: MediaPathMapEntry[] = [];
  for (const row of v) {
    if (!row || typeof row !== "object") continue;
    pushMapRow(out, row as Record<string, unknown>);
  }
  return out;
}

export function parseMediaPathMapJsonLenient(raw: string | undefined): MediaPathMapEntry[] {
  if (!raw?.trim()) return [];
  try {
    return parseMediaPathMapJson(raw);
  } catch (e) {
    console.warn(
      "[Home Cinema] Skipping invalid MEDIA_PATH_MAP_* JSON:",
      e instanceof Error ? e.message : e
    );
    return [];
  }
}

function withDefaultLibraryCategory(
  rows: MediaPathMapEntry[],
  category: SmbLibraryCategoryHint
): MediaPathMapEntry[] {
  return rows.map((e) => ({
    ...e,
    libraryCategory: e.libraryCategory ?? category,
  }));
}

/**
 * Merge `MEDIA_PATH_MAP_JSON` (strict when non-empty) with optional
 * `MEDIA_PATH_MAP_MOVIES` / `MEDIA_PATH_MAP_TV` / `MEDIA_PATH_MAP_MUSIC` (lenient).
 * Split lists default their `libraryCategory` when omitted.
 */
export function loadMediaPathMapsFromEnv(): MediaPathMapEntry[] {
  const legacyRaw = (process.env.MEDIA_PATH_MAP_JSON ?? "").trim();
  const legacy =
    legacyRaw.length > 0 ? parseMediaPathMapJson(process.env.MEDIA_PATH_MAP_JSON) : [];
  const movies = withDefaultLibraryCategory(
    parseMediaPathMapJsonLenient(process.env.MEDIA_PATH_MAP_MOVIES),
    "movie"
  );
  const tv = withDefaultLibraryCategory(
    parseMediaPathMapJsonLenient(process.env.MEDIA_PATH_MAP_TV),
    "tv"
  );
  const music = withDefaultLibraryCategory(
    parseMediaPathMapJsonLenient(process.env.MEDIA_PATH_MAP_MUSIC),
    "music"
  );
  return [...legacy, ...movies, ...tv, ...music];
}

/**
 * Optional map used **only** for Jellyfin resume import / playback-state push (`Item.Path` → catalog).
 * Env: `JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON`, falling back to the legacy `PLEX_MEDIA_PATH_MAP_SYNC_JSON`
 * (same shape: rows keyed by `localPath` + `pathPrefix` matching the NAS mount Jellyfin reports).
 */
export function loadJellyfinSyncMediaPathMapsFromEnv(): MediaPathMapEntry[] {
  const raw = (process.env.JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON ?? "").trim();
  if (raw) return parseMediaPathMapJsonLenient(raw);
  return parseMediaPathMapJsonLenient(process.env.PLEX_MEDIA_PATH_MAP_SYNC_JSON);
}

/** @deprecated Use [loadJellyfinSyncMediaPathMapsFromEnv]. */
export function loadPlexSyncMediaPathMapsFromEnv(): MediaPathMapEntry[] {
  return loadJellyfinSyncMediaPathMapsFromEnv();
}

/** True when any `MEDIA_PATH_MAP_*` env is non-empty. */
export function mediaPathMapsFromEnvConfigured(): boolean {
  return [
    process.env.MEDIA_PATH_MAP_JSON,
    process.env.MEDIA_PATH_MAP_MOVIES,
    process.env.MEDIA_PATH_MAP_TV,
    process.env.MEDIA_PATH_MAP_MUSIC,
  ].some((k) => (k ?? "").trim().length > 0);
}

/** Role counts after merge (for `/api/health` and startup warnings). */
export function mediaPathMapsFromEnvRoleStats(): MediaPathMapJsonRoleStats {
  const empty: MediaPathMapJsonRoleStats = {
    jsonConfigured: false,
    objectRowCount: 0,
    rowsWithSmbUrl: 0,
    rowsLocalPathOnly: 0,
  };
  try {
    const entries = loadMediaPathMapsFromEnv();
    if (entries.length === 0) return empty;
    let rowsWithSmbUrl = 0;
    let rowsLocalPathOnly = 0;
    for (const row of entries) {
      if (row.smb?.trim()) rowsWithSmbUrl++;
      else if (row.localPath?.trim()) rowsLocalPathOnly++;
    }
    return {
      jsonConfigured: true,
      objectRowCount: entries.length,
      rowsWithSmbUrl,
      rowsLocalPathOnly,
    };
  } catch {
    return { jsonConfigured: true, objectRowCount: 0, rowsWithSmbUrl: 0, rowsLocalPathOnly: 0 };
  }
}

/** Longest matching `pathPrefix` wins. */
export function resolveLibraryPathForMappedFile(
  filePath: string,
  mappings: MediaPathMapEntry[]
): ResolvedLibraryPath {
  const norm = filePath.replace(/\\/g, "/");
  const withPrefix = mappings.filter((m) => m.pathPrefix);
  if (withPrefix.length === 0) {
    throw new Error(
      "No pathPrefix rows in the provided map; for Jellyfin sync set JELLYFIN_MEDIA_PATH_MAP_SYNC_JSON."
    );
  }
  const entry =
    withPrefix
      .slice()
      .sort((a, b) => (b.pathPrefix!.length) - (a.pathPrefix!.length))
      .find((m) => norm.startsWith(m.pathPrefix!)) ?? null;
  if (!entry) {
    throw new Error(
      `No MEDIA_PATH_MAP_JSON entry matched file path: ${filePath}`
    );
  }
  const rel = norm.slice(entry.pathPrefix!.length).replace(/^\/+/, "");

  if (entry.localPath?.trim()) {
    const base = normalizeLocalPathBase(entry.localPath);
    const combined = rel ? `${base}/${rel}` : base;
    const normalized = combined.replace(/\/+/g, "/");
    if (sshLibraryConfigured()) {
      return { backend: "ssh", remotePath: normalized };
    }
    return {
      backend: "local",
      absolutePath: normalized,
    };
  }

  if (entry.smb?.trim()) {
    throw new Error(
      "Legacy smb:// MEDIA_PATH_MAP rows are no longer supported; use localPath with LIBRARY_SSH_* when needed"
    );
  }

  throw new Error("Matched map row has no localPath");
}

/** @deprecated Legacy SMB mapping — always throws. */
export function resolveSmbPathForMappedFile(
  filePath: string,
  mappings: MediaPathMapEntry[]
): ResolvedSmbPath {
  void filePath;
  void mappings;
  throw new Error("Legacy smb:// MEDIA_PATH_MAP rows are no longer supported");
}
