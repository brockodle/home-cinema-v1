import type { SmbLibraryCategoryHint } from "./media-paths.js";
import { normalizeLocalLibraryBase } from "./local-library-path.js";

export type PendingSmbRootLike = {
  url: string;
  libraryLabel?: string;
  libraryCategory?: SmbLibraryCategoryHint;
};

export type PendingLocalRootLike = {
  localPath: string;
  libraryLabel?: string;
  libraryCategory?: SmbLibraryCategoryHint;
};

/**
 * Optional `smb://` URL of the dedicated music video library folder (Synology-style).
 * When set:
 * - Merged into Media library roots (as `libraryCategory: music_video`) if missing from the map.
 * - Existing map row with the same URL is upgraded to `music_video`.
 * - Full catalog discovery walks this root **before** other roots.
 * - "Refresh Music videos collection" scans **only** this root (plus any other roots tagged `music_video`).
 * - Path heuristics (`Music Videos/` under a movie root) are **disabled** so only this tree + IMVDb/pin define auto music videos.
 */
/** Case-insensitive SMB URL key; decodes `%20` so env and map rows match reliably. */
export function normalizeSmbLibraryUrlForCompare(url: string): string {
  const trimmed = url.trim().replace(/\/+$/, "");
  try {
    return decodeURIComponent(trimmed).toLowerCase();
  } catch {
    return trimmed.toLowerCase();
  }
}

export function getConfiguredMusicVideoLibraryUrlNormalized(): string | null {
  const raw = (process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL ?? "").trim();
  if (!raw || !raw.toLowerCase().startsWith("smb://")) return null;
  return normalizeSmbLibraryUrlForCompare(raw);
}

export function getConfiguredMusicVideoLocalPathNormalized(): string | null {
  const raw = (process.env.LOCAL_MUSIC_VIDEOS_LIBRARY_PATH ?? "").trim();
  if (!raw) return null;
  return normalizeLocalLibraryBase(raw).toLowerCase();
}

export function configuredMusicVideoLibrarySmbScanEnabled(): boolean {
  return getConfiguredMusicVideoLibraryUrlNormalized() != null;
}

export function configuredMusicVideoLibraryLocalScanEnabled(): boolean {
  return getConfiguredMusicVideoLocalPathNormalized() != null;
}

export function configuredMusicVideoLibraryScanEnabled(): boolean {
  return (
    configuredMusicVideoLibrarySmbScanEnabled() ||
    configuredMusicVideoLibraryLocalScanEnabled()
  );
}

export function libraryEntryMatchesConfiguredMusicVideoUrl(entry: {
  url: string;
}): boolean {
  const w = getConfiguredMusicVideoLibraryUrlNormalized();
  if (!w) return false;
  return normalizeSmbLibraryUrlForCompare(entry.url) === w;
}

export function localLibraryEntryMatchesConfiguredMusicVideoPath(entry: {
  localBasePath?: string;
  remoteBasePath?: string;
}): boolean {
  const w = getConfiguredMusicVideoLocalPathNormalized();
  if (!w) return false;
  const base = entry.localBasePath ?? entry.remoteBasePath ?? "";
  if (!base) return false;
  return normalizeLocalLibraryBase(base).toLowerCase() === w;
}

/**
 * SMB roots to walk for "Refresh Music videos collection" — never the full library.
 */
export function selectMusicVideoDiscoverRoots<
  T extends {
    url?: string;
    localBasePath?: string;
    remoteBasePath?: string;
    libraryCategory?: SmbLibraryCategoryHint;
    backend?: string;
  },
>(working: T[]): { roots: T[]; scanWarning?: string } {
  const tagged = working.filter((e) => e.libraryCategory === "music_video");
  if (configuredMusicVideoLibraryLocalScanEnabled()) {
    const matched = working.filter(
      (e) =>
        ((e.backend === "local" || e.backend === "ssh") &&
          localLibraryEntryMatchesConfiguredMusicVideoPath({
            localBasePath:
              e.backend === "local" ? e.localBasePath : undefined,
            remoteBasePath:
              e.backend === "ssh" ? e.remoteBasePath : undefined,
          })) ||
        e.libraryCategory === "music_video"
    );
    if (matched.length > 0) return { roots: matched };
    return {
      roots: tagged,
      scanWarning:
        "Music videos refresh: LOCAL_MUSIC_VIDEOS_LIBRARY_PATH did not match any connected local root — skipped scanning other trees.",
    };
  }
  if (configuredMusicVideoLibrarySmbScanEnabled()) {
    const matched = working.filter(
      (e) =>
        (typeof e.url === "string" &&
          libraryEntryMatchesConfiguredMusicVideoUrl({ url: e.url })) ||
        e.libraryCategory === "music_video"
    );
    if (matched.length > 0) return { roots: matched };
    return {
      roots: tagged,
      scanWarning:
        "Music videos refresh: SMB_MUSIC_VIDEOS_LIBRARY_URL did not match any connected SMB root — skipped scanning Movies/TV/Music trees. Re-enriching existing Music videos tab rows only. Check host, share, and path (spaces vs %20).",
    };
  }
  if (tagged.length > 0) return { roots: tagged };
  return {
    roots: [],
    scanWarning:
      "Music videos refresh: no library root with libraryCategory music_video. Set SMB_MUSIC_VIDEOS_LIBRARY_URL or tag the share in MEDIA_PATH_MAP_*.",
  };
}

/**
 * Append or upgrade a pending root row so the configured MV URL is part of the library.
 */
export function mergeConfiguredMusicVideoLibraryIntoPendingRoots<
  T extends PendingSmbRootLike,
>(pending: T[]): T[] {
  const raw = (process.env.SMB_MUSIC_VIDEOS_LIBRARY_URL ?? "").trim();
  if (!raw || !raw.toLowerCase().startsWith("smb://")) return pending;
  const url = raw.replace(/\/+$/, "");
  const key = normalizeSmbLibraryUrlForCompare(url);
  const idx = pending.findIndex(
    (p) => normalizeSmbLibraryUrlForCompare(p.url) === key
  );
  if (idx >= 0) {
    const cur = pending[idx]!;
    const next = [...pending];
    next[idx] = {
      ...cur,
      libraryCategory: "music_video",
      libraryLabel: cur.libraryLabel?.trim()
        ? cur.libraryLabel
        : "Music videos",
    } as T;
    return next;
  }
  return [
    ...pending,
    {
      url,
      libraryLabel: "Music videos",
      libraryCategory: "music_video" as const,
    } as T,
  ];
}

export function mergeConfiguredMusicVideoLocalIntoPendingRoots<
  T extends PendingLocalRootLike,
>(pending: T[]): T[] {
  const raw = (process.env.LOCAL_MUSIC_VIDEOS_LIBRARY_PATH ?? "").trim();
  if (!raw) return pending;
  const localPath = normalizeLocalLibraryBase(raw);
  const key = localPath.toLowerCase();
  const idx = pending.findIndex(
    (p) => normalizeLocalLibraryBase(p.localPath).toLowerCase() === key
  );
  if (idx >= 0) {
    const cur = pending[idx]!;
    const next = [...pending];
    next[idx] = {
      ...cur,
      libraryCategory: "music_video",
      libraryLabel: cur.libraryLabel?.trim()
        ? cur.libraryLabel
        : "Music videos",
    } as T;
    return next;
  }
  return [
    ...pending,
    {
      localPath,
      libraryLabel: "Music videos",
      libraryCategory: "music_video" as const,
    } as T,
  ];
}
