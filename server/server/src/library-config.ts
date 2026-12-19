import type { MediaPathMapEntry, LibraryCategoryHint } from "./media-paths.js";
import type { LibraryRootEntry } from "./library-root.js";
import { readLibraryEnvTrimmed, warnLegacySmbConfig } from "./library-env.js";

export type { LibraryRootEntry } from "./library-root.js";
export { libraryRootIsLocal } from "./library-root.js";
import { normalizeLocalLibraryBase } from "./local-library-path.js";
import { sshLibraryConfigured, loadSshLibraryConfig } from "./ssh-library-env.js";
import {
  mergeConfiguredMusicVideoLocalIntoPendingRoots,
} from "./library-music-video-env.js";

/** @deprecated Use [LibraryRootEntry] from ./library-root.js */
export type SmbLibraryRootEntry = LibraryRootEntry;

function labelForLocalRoot(localBasePath: string, libraryLabel?: string): string {
  const base = normalizeLocalLibraryBase(localBasePath);
  const parts = base.split("/").filter(Boolean);
  const vol = parts.length >= 2 ? parts[parts.length - 2]! : parts[0] ?? "local";
  if (libraryLabel?.trim()) return `${vol} › ${libraryLabel.trim()}`;
  const leaf = parts[parts.length - 1] ?? "library";
  return `${vol} › ${leaf}`;
}

type PendingLocalRoot = {
  localPath: string;
  libraryLabel?: string;
  libraryCategory?: LibraryCategoryHint;
};

function mergePendingLocalRoots(
  rows: PendingLocalRoot[]
): PendingLocalRoot[] {
  const order: string[] = [];
  const byKey = new Map<string, PendingLocalRoot>();
  for (const p of rows) {
    const base = normalizeLocalLibraryBase(p.localPath);
    const key = base.toLowerCase();
    const existing = byKey.get(key);
    if (!existing) {
      byKey.set(key, { ...p, localPath: base });
      order.push(key);
      continue;
    }
    if (!existing.libraryCategory && p.libraryCategory) {
      existing.libraryCategory = p.libraryCategory;
    }
    if (!existing.libraryLabel && p.libraryLabel) {
      existing.libraryLabel = p.libraryLabel;
    }
  }
  return order.map((k) => byKey.get(k)!);
}

function warnIgnoredLegacySmbRows(mediaPathMaps: MediaPathMapEntry[]): void {
  for (const m of mediaPathMaps) {
    if (m.smb?.trim()) {
      warnLegacySmbConfig(`MEDIA_PATH_MAP row with smb=${m.smb.trim()}`);
    }
  }
  const rootsJson = readLibraryEnvTrimmed("LIBRARY_ROOTS", "SMB_LIBRARY_ROOTS");
  if (rootsJson) warnLegacySmbConfig("LIBRARY_ROOTS / SMB_LIBRARY_ROOTS");
  const single = readLibraryEnvTrimmed("LIBRARY_URL", "SMB_LIBRARY_URL");
  if (single.startsWith("smb://")) warnLegacySmbConfig("LIBRARY_URL / SMB_LIBRARY_URL");
}

/**
 * Resolve library roots (local paths or SSH/SFTP remote paths) from env + `MEDIA_PATH_MAP_*`.
 */
export function loadLibraryRoots(
  mediaPathMaps: MediaPathMapEntry[]
): LibraryRootEntry[] {
  warnIgnoredLegacySmbRows(mediaPathMaps);

  const localFromMap: PendingLocalRoot[] = [];
  for (const m of mediaPathMaps) {
    if (m.localPath?.trim()) {
      localFromMap.push({
        localPath: m.localPath.trim(),
        libraryLabel: m.libraryLabel,
        libraryCategory: m.libraryCategory,
      });
    }
  }

  let localPending = mergePendingLocalRoots(localFromMap);
  localPending = mergeConfiguredMusicVideoLocalIntoPendingRoots(localPending);

  const out: LibraryRootEntry[] = [];
  let id = 0;
  for (const raw of localPending) {
    const localBasePath = normalizeLocalLibraryBase(raw.localPath);
    const label = labelForLocalRoot(localBasePath, raw.libraryLabel);
    if (sshLibraryConfigured()) {
      const cfg = loadSshLibraryConfig();
      const host = cfg?.host ?? "ssh";
      const url = `ssh://${host}${localBasePath}`;
      out.push({
        id: id++,
        label,
        url,
        backend: "ssh",
        remoteBasePath: localBasePath,
        ...(raw.libraryCategory ? { libraryCategory: raw.libraryCategory } : {}),
      });
    } else {
      const url = `file://${localBasePath}`;
      out.push({
        id: id++,
        label,
        url,
        backend: "local",
        localBasePath,
        ...(raw.libraryCategory ? { libraryCategory: raw.libraryCategory } : {}),
      });
    }
  }
  return out;
}

/** @deprecated Use [loadLibraryRoots]. */
export function loadSmbLibraryRoots(
  mediaPathMaps: MediaPathMapEntry[]
): LibraryRootEntry[] {
  return loadLibraryRoots(mediaPathMaps);
}
