import path from "node:path";
import type { LibraryRootEntry } from "./library-config.js";
import type {
  MediaPathMapEntry,
  ResolvedLibraryPath,
} from "./media-paths.js";
import {
  loadJellyfinSyncMediaPathMapsFromEnv,
  resolveLibraryPathForMappedFile,
} from "./media-paths.js";
import { normalizeLocalLibraryBase } from "./local-library-path.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import {
  jellyfinConfigured,
  jellyfinFetchJson,
  jellyfinUserId,
  type JellyfinItem,
  type JellyfinItemsResponse,
} from "./jellyfin-client.js";
import {
  mergePlaybackProgressEntries,
  playbackProgressKey,
  replacePlaybackProgressEntries,
  type PlaybackProgressEntry,
} from "./playback-progress.js";

export { loadJellyfinSyncMediaPathMapsFromEnv };

const TICKS_PER_SECOND = 10_000_000;

/** Seconds → Jellyfin `Ticks` (100ns units), rounded to the nearest tick. */
export function secToTicks(sec: number): number {
  return Math.round(Math.max(0, sec) * TICKS_PER_SECOND);
}

/** Jellyfin `Ticks` (100ns units) → seconds. */
export function ticksToSec(ticks: number): number {
  return ticks > 0 ? ticks / TICKS_PER_SECOND : 0;
}

/** True when Jellyfin env is set and playback-state push should run (opt-out via `JELLYFIN_SYNC_PROGRESS=0`). */
export function jellyfinProgressPushConfigured(): boolean {
  const off = /^(0|false|off|no)$/i.test(
    (process.env.JELLYFIN_SYNC_PROGRESS ?? "").trim()
  );
  if (off) return false;
  return jellyfinConfigured();
}

/** True when Jellyfin import API can run (env set + at least one usable sync path-map row). */
export function jellyfinImportEnvReady(): boolean {
  if (!jellyfinConfigured()) return false;
  const maps = loadJellyfinSyncMediaPathMapsFromEnv();
  return maps.some(
    (m) =>
      Boolean(m.pathPrefix?.trim()) &&
      (Boolean(m.smb?.trim()) || Boolean(m.localPath?.trim()))
  );
}

function normalizeAbsPath(p: string): string {
  return p.replace(/\\/g, "/").replace(/\/+/g, "/").trim();
}

/**
 * Absolute NAS-visible path for a catalog item, built from the library root's base path + relative
 * path (roots already point at the same NAS mounts Jellyfin scans, e.g. `/media/syno1/Movies/…`).
 */
export function nasFilePathForCatalogItem(
  rootId: number,
  rel: string,
  roots: LibraryRootEntry[],
  _maps: MediaPathMapEntry[]
): string | null {
  const entry = roots.find((r) => r.id === rootId);
  if (!entry) return null;
  const base =
    entry.backend === "local" ? entry.localBasePath : entry.remoteBasePath;
  const tail = normalizeLibraryCatalogRelPath(rel);
  const combined = tail ? `${base}/${tail}` : base;
  return normalizeAbsPath(combined);
}

/**
 * Map a Home-Cinema-visible NAS absolute path to the path Jellyfin reports on `Item.Path`,
 * via the longest matching `localPath` → `pathPrefix` row in [maps].
 */
export function jellyfinPathForNasFile(
  nasAbsPath: string,
  maps: MediaPathMapEntry[]
): string | null {
  const norm = normalizeAbsPath(nasAbsPath);
  const withLocal = maps.filter(
    (m) => m.localPath?.trim() && m.pathPrefix?.trim()
  );
  const hit = withLocal
    .slice()
    .sort((a, b) => b.localPath!.length - a.localPath!.length)
    .find((m) => {
      const base = normalizeAbsPath(m.localPath!).replace(/\/$/, "");
      return norm === base || norm.startsWith(`${base}/`);
    });
  if (!hit) return null;
  const base = normalizeAbsPath(hit.localPath!).replace(/\/$/, "");
  const rel = norm.slice(base.length).replace(/^\/+/, "");
  const prefix = hit.pathPrefix!.replace(/\/+$/, "");
  return normalizeAbsPath(rel ? `${prefix}/${rel}` : prefix);
}

/** Reverse of [nasFilePathForCatalogItem]: which library root + relative path a NAS path belongs to. */
export function catalogRelFromResolvedLibraryPath(
  roots: LibraryRootEntry[],
  resolved: ResolvedLibraryPath
): { rootId: number; rel: string } | null {
  const wantPath =
    resolved.backend === "local"
      ? path.resolve(resolved.absolutePath)
      : path.resolve(normalizeLocalLibraryBase(resolved.remotePath));
  let best: { root: LibraryRootEntry; rel: string; score: number } | null =
    null;
  for (const e of roots) {
    if (e.backend !== "local" && e.backend !== "ssh") continue;
    const baseRaw = e.backend === "local" ? e.localBasePath : e.remoteBasePath;
    const base = path.resolve(normalizeLocalLibraryBase(baseRaw));
    if (wantPath !== base && !wantPath.startsWith(base + path.sep)) continue;
    const rel = normalizeLibraryCatalogRelPath(path.relative(base, wantPath));
    if (!rel) continue;
    const score = base.length;
    if (!best || score > best.score) best = { root: e, rel, score };
  }
  return best ? { rootId: best.root.id, rel: best.rel } : null;
}

/** Home-Cinema catalog root + relative path for a Jellyfin item's raw `Path` field. */
export function catalogRelFromJellyfinPath(
  jellyfinPath: string,
  roots: LibraryRootEntry[],
  maps: MediaPathMapEntry[]
): { rootId: number; rel: string } | null {
  let resolved: ResolvedLibraryPath;
  try {
    resolved = resolveLibraryPathForMappedFile(jellyfinPath, maps);
  } catch {
    return null;
  }
  return catalogRelFromResolvedLibraryPath(roots, resolved);
}

function fileNameOf(p: string): string {
  const norm = normalizeAbsPath(p);
  const idx = norm.lastIndexOf("/");
  return idx >= 0 ? norm.slice(idx + 1) : norm;
}

function fileStemOf(fileName: string): string {
  return fileName.replace(/\.[^.]+$/, "");
}

/** Season / Series folder names are poor Jellyfin SearchTerms — skip them when walking ancestors. */
export function isJellyfinSeasonFolderName(name: string): boolean {
  const n = name.trim();
  return /^(season|series)\s*\d+/i.test(n) || /^s\d{1,2}$/i.test(n);
}

/**
 * Folder names from a Jellyfin absolute path to try as SearchTerm (deepest first).
 * Skips the file basename, season folders, and generic silo labels.
 */
export function jellyfinPathAncestorSearchTerms(jfPath: string): string[] {
  const parts = normalizeAbsPath(jfPath).split("/").filter(Boolean);
  const terms: string[] = [];
  for (let i = parts.length - 2; i >= 0; i--) {
    const seg = parts[i]!;
    if (isJellyfinSeasonFolderName(seg)) continue;
    if (/^(tv shows|movies|music|music videos|media)$/i.test(seg)) continue;
    terms.push(seg);
  }
  return terms;
}

function pickItemByExactPath(
  items: JellyfinItem[],
  jfPath: string
): JellyfinItem | undefined {
  const wantKey = normalizeAbsPath(jfPath).toLowerCase();
  return (
    items.find(
      (it) => normalizeAbsPath(it.Path ?? "").toLowerCase() === wantKey
    ) ??
    items.find((it) =>
      normalizeAbsPath(it.Path ?? "").toLowerCase().endsWith(wantKey)
    )
  );
}

async function jellyfinSearchItems(opts: {
  searchTerm: string;
  includeItemTypes: string;
  recursive?: boolean;
  parentId?: string;
  limit?: string;
}): Promise<JellyfinItem[]> {
  if (!opts.searchTerm.trim() && !opts.parentId) return [];
  const userId = jellyfinUserId();
  const qs = new URLSearchParams({
    Recursive: opts.recursive === false ? "false" : "true",
    IncludeItemTypes: opts.includeItemTypes,
    Fields: "Path,UserData",
    Limit: opts.limit ?? "50",
  });
  if (opts.searchTerm.trim()) qs.set("SearchTerm", opts.searchTerm.trim());
  if (opts.parentId?.trim()) qs.set("ParentId", opts.parentId.trim());
  const data = (await jellyfinFetchJson(
    `/Users/${encodeURIComponent(userId)}/Items?${qs.toString()}`
  )) as JellyfinItemsResponse | null;
  return data?.Items ?? [];
}

async function jellyfinSearchItemsByFileName(
  fileName: string
): Promise<JellyfinItem[]> {
  return jellyfinSearchItems({
    searchTerm: fileName,
    includeItemTypes: "Movie,Episode",
    limit: "25",
  });
}

async function jellyfinListChildren(
  parentId: string,
  opts?: { recursive?: boolean; includeItemTypes?: string; limit?: string }
): Promise<JellyfinItem[]> {
  const userId = jellyfinUserId();
  const qs = new URLSearchParams({
    ParentId: parentId,
    Recursive: opts?.recursive ? "true" : "false",
    Fields: "Path,UserData",
    Limit: opts?.limit ?? "5000",
  });
  if (opts?.includeItemTypes) {
    qs.set("IncludeItemTypes", opts.includeItemTypes);
  }
  const data = (await jellyfinFetchJson(
    `/Users/${encodeURIComponent(userId)}/Items?${qs.toString()}`
  )) as JellyfinItemsResponse | null;
  return data?.Items ?? [];
}

type JellyfinVirtualFolder = {
  Name?: string;
  ItemId?: string;
  Locations?: string[];
};

/**
 * Resolve Item.Id by walking VirtualFolders → children whose `Path` matches each
 * path segment. Reliable for `SxxExx.mkv` libraries where SearchTerm only indexes titles.
 */
async function resolveJellyfinItemIdByPathWalk(
  jfPath: string
): Promise<string | null> {
  const want = normalizeAbsPath(jfPath);
  const wantLower = want.toLowerCase();
  let folders: JellyfinVirtualFolder[];
  try {
    const raw = await jellyfinFetchJson("/Library/VirtualFolders");
    folders = Array.isArray(raw) ? (raw as JellyfinVirtualFolder[]) : [];
  } catch (e) {
    console.warn(
      "[Home Cinema] Jellyfin VirtualFolders failed:",
      e instanceof Error ? e.message : e
    );
    return null;
  }

  for (const lib of folders) {
    const libId = (lib.ItemId ?? "").trim();
    if (!libId) continue;
    const locations = (lib.Locations ?? [])
      .map((l) => normalizeAbsPath(l).replace(/\/+$/, ""))
      .filter(Boolean)
      .sort((a, b) => b.length - a.length);
    const loc = locations.find(
      (l) => wantLower === l.toLowerCase() || wantLower.startsWith(`${l.toLowerCase()}/`)
    );
    if (!loc) continue;

    const rel = want.slice(loc.length).replace(/^\/+/, "");
    if (!rel) return libId;
    const segments = rel.split("/").filter(Boolean);
    let parentId = libId;
    let built = loc;

    for (let i = 0; i < segments.length; i++) {
      const seg = segments[i]!;
      built = `${built}/${seg}`;
      const builtLower = built.toLowerCase();
      let kids: JellyfinItem[];
      try {
        kids = await jellyfinListChildren(parentId, { recursive: false });
      } catch (e) {
        console.warn(
          "[Home Cinema] Jellyfin children list failed:",
          e instanceof Error ? e.message : e
        );
        return null;
      }
      const hit =
        kids.find(
          (k) => normalizeAbsPath(k.Path ?? "").toLowerCase() === builtLower
        ) ?? null;
      if (!hit?.Id) return null;
      if (i === segments.length - 1) return hit.Id;
      parentId = hit.Id;
    }
  }
  return null;
}

/**
 * Fallback: SearchTerm on an ancestor folder, then Path-match recursive children.
 * Tries name variants because Jellyfin often indexes "Star Trek: The Next Generation"
 * while the folder is "Star Trek The Next Generation".
 */
function jellyfinSearchTermVariants(term: string): string[] {
  const out: string[] = [];
  const add = (s: string) => {
    const t = s.trim();
    if (t && !out.includes(t)) out.push(t);
  };
  add(term);
  add(term.replace(/\b(Star Trek|Star Wars)\s+(The\b)/i, "$1: $2"));
  add(term.replace(/^(.+?)\s+(The\s+.+)$/i, "$1: $2"));
  const words = term.split(/\s+/).filter(Boolean);
  if (words.length >= 2) add(words.slice(-2).join(" "));
  if (words.length >= 3) add(words.slice(-3).join(" "));
  return out;
}

async function resolveJellyfinItemIdByAncestorPath(
  jfPath: string
): Promise<string | null> {
  const want = normalizeAbsPath(jfPath);
  for (const term of jellyfinPathAncestorSearchTerms(jfPath)) {
    for (const searchTerm of jellyfinSearchTermVariants(term)) {
      let containers: JellyfinItem[];
      try {
        containers = await jellyfinSearchItems({
          searchTerm,
          includeItemTypes: "Series,Folder,Movie,BoxSet",
          limit: "25",
        });
      } catch (e) {
        console.warn(
          "[Home Cinema] Jellyfin ancestor search failed:",
          e instanceof Error ? e.message : e
        );
        continue;
      }
      const wantLower = want.toLowerCase();
      const container =
        containers.find((c) => {
          const p = normalizeAbsPath(c.Path ?? "").toLowerCase();
          return p && (wantLower === p || wantLower.startsWith(`${p}/`));
        }) ?? null;
      if (!container?.Id) continue;

      let children: JellyfinItem[];
      try {
        children = await jellyfinListChildren(container.Id, {
          recursive: true,
          includeItemTypes: "Movie,Episode",
        });
      } catch (e) {
        console.warn(
          "[Home Cinema] Jellyfin children list failed:",
          e instanceof Error ? e.message : e
        );
        continue;
      }
      const hit = pickItemByExactPath(children, want);
      if (hit?.Id) return hit.Id;
    }
  }
  return null;
}

/** Resolve the Jellyfin `Item.Id` matching a Home Cinema catalog item (path match). */
export async function resolveJellyfinItemIdForCatalogItem(
  root: number,
  rel: string,
  roots: LibraryRootEntry[],
  maps: MediaPathMapEntry[]
): Promise<string | null> {
  const nas = nasFilePathForCatalogItem(root, rel, roots, maps);
  if (!nas) return null;
  const jfPath = jellyfinPathForNasFile(nas, maps);
  if (!jfPath) return null;
  const fileName = fileNameOf(jfPath);
  if (!fileName) return null;

  // 1) Metadata/filename SearchTerm (works when Jellyfin Name ≈ file stem).
  for (const term of [fileName, fileStemOf(fileName)]) {
    if (!term.trim()) continue;
    try {
      const items = await jellyfinSearchItemsByFileName(term);
      const hit = pickItemByExactPath(items, jfPath);
      if (hit?.Id) return hit.Id;
    } catch (e) {
      console.warn(
        "[Home Cinema] Jellyfin item search failed:",
        e instanceof Error ? e.message : e
      );
    }
  }

  // 2) VirtualFolders path walk (reliable for SxxExx filenames).
  const byWalk = await resolveJellyfinItemIdByPathWalk(jfPath);
  if (byWalk) return byWalk;

  // 3) Ancestor SearchTerm variants + children Path match.
  return resolveJellyfinItemIdByAncestorPath(jfPath);
}

/** Mark a Jellyfin item played for the sync user (`POST /Users/{userId}/PlayedItems/{itemId}`). */
export async function markJellyfinPlayed(itemId: string): Promise<void> {
  if (!jellyfinProgressPushConfigured()) return;
  const id = itemId.trim();
  if (!id) return;
  const userId = jellyfinUserId();
  await jellyfinFetchJson(
    `/Users/${encodeURIComponent(userId)}/PlayedItems/${encodeURIComponent(id)}`,
    { method: "POST" }
  );
}

/** Mark a Jellyfin item unplayed for the sync user (`DELETE /Users/{userId}/PlayedItems/{itemId}`). */
export async function markJellyfinUnplayed(itemId: string): Promise<void> {
  if (!jellyfinProgressPushConfigured()) return;
  const id = itemId.trim();
  if (!id) return;
  const userId = jellyfinUserId();
  await jellyfinFetchJson(
    `/Users/${encodeURIComponent(userId)}/PlayedItems/${encodeURIComponent(id)}`,
    { method: "DELETE" }
  );
}

/** Push resume position (not played) for a Jellyfin item (`POST /Users/{userId}/Items/{itemId}/UserData`). */
async function postJellyfinResumeUserData(
  itemId: string,
  positionSec: number
): Promise<void> {
  const userId = jellyfinUserId();
  await jellyfinFetchJson(
    `/Users/${encodeURIComponent(userId)}/Items/${encodeURIComponent(itemId)}/UserData`,
    {
      method: "POST",
      body: {
        PlaybackPositionTicks: secToTicks(positionSec),
        Played: false,
      },
    }
  );
}

/** Push local progress to Jellyfin (mark played, or push resume ticks otherwise). */
export async function pushJellyfinPlaybackState(
  entry: PlaybackProgressEntry
): Promise<boolean> {
  if (!jellyfinProgressPushConfigured()) return false;
  const itemId = (entry.jellyfinItemId ?? "").trim();
  if (!itemId) return false;
  try {
    if (entry.completed) {
      await markJellyfinPlayed(itemId);
    } else {
      await postJellyfinResumeUserData(itemId, entry.positionSec);
    }
    return true;
  } catch (e) {
    console.warn(
      "[Home Cinema] Jellyfin playback-state push failed:",
      e instanceof Error ? e.message : e
    );
    return false;
  }
}

function userDataIndicatesCompleted(u: JellyfinItem["UserData"]): boolean {
  if (!u) return false;
  if (u.Played === true) return true;
  if (typeof u.PlayedPercentage === "number" && u.PlayedPercentage >= 95) {
    return true;
  }
  return false;
}

function playbackEntryFromJellyfinItem(
  item: JellyfinItem,
  roots: LibraryRootEntry[],
  maps: MediaPathMapEntry[]
): PlaybackProgressEntry | null {
  const itemPath = (item.Path ?? "").trim();
  if (!itemPath) return null;
  const hit = catalogRelFromJellyfinPath(itemPath, roots, maps);
  if (!hit) return null;
  const u = item.UserData;
  const durationSec =
    item.RunTimeTicks && item.RunTimeTicks > 0
      ? Math.round(ticksToSec(item.RunTimeTicks))
      : null;
  const completed = userDataIndicatesCompleted(u);
  const positionSec = completed
    ? durationSec ?? Math.round(ticksToSec(u?.PlaybackPositionTicks ?? 0))
    : Math.round(ticksToSec(u?.PlaybackPositionTicks ?? 0));
  return {
    root: hit.rootId,
    path: hit.rel,
    positionSec,
    durationSec,
    updatedAt: u?.LastPlayedDate
      ? new Date(u.LastPlayedDate).toISOString()
      : new Date().toISOString(),
    completed,
    jellyfinItemId: item.Id,
  };
}

async function fetchJellyfinResumableItems(): Promise<JellyfinItem[]> {
  const userId = jellyfinUserId();
  const qs = new URLSearchParams({
    Recursive: "true",
    IncludeItemTypes: "Movie,Episode",
    Fields: "Path,UserData",
    Limit: "300",
  });
  const data = (await jellyfinFetchJson(
    `/Users/${encodeURIComponent(userId)}/Items/Resume?${qs.toString()}`
  )) as JellyfinItemsResponse | null;
  return data?.Items ?? [];
}

async function fetchJellyfinPlayedItems(): Promise<JellyfinItem[]> {
  const userId = jellyfinUserId();
  const qs = new URLSearchParams({
    Recursive: "true",
    IncludeItemTypes: "Movie,Episode",
    Filters: "IsPlayed",
    Fields: "Path,UserData",
    Limit: "5000",
  });
  const data = (await jellyfinFetchJson(
    `/Users/${encodeURIComponent(userId)}/Items?${qs.toString()}`
  )) as JellyfinItemsResponse | null;
  return data?.Items ?? [];
}

export type JellyfinImportResult = {
  imported: number;
  skipped: number;
  resumeImported: number;
  watchedImported: number;
  playableRowsFromJellyfin: number;
  unmatchedSample: string[];
};

/** Fetch Jellyfin resumable + played items and merge (or replace) them into the local progress store. */
export async function importJellyfinResumeProgressToStore(opts: {
  replace: boolean;
  maps: MediaPathMapEntry[];
  roots: LibraryRootEntry[];
}): Promise<JellyfinImportResult> {
  const [resumable, played] = await Promise.all([
    fetchJellyfinResumableItems(),
    fetchJellyfinPlayedItems(),
  ]);
  const byId = new Map<string, JellyfinItem>();
  for (const it of [...resumable, ...played]) {
    if (it.Id) byId.set(it.Id, it);
  }
  const items = [...byId.values()];

  const seen = new Map<string, PlaybackProgressEntry>();
  let skipped = 0;
  let resumeImported = 0;
  let watchedImported = 0;
  const unmatched: string[] = [];

  for (const item of items) {
    const ent = playbackEntryFromJellyfinItem(item, opts.roots, opts.maps);
    if (!ent) {
      skipped++;
      if (item.Path?.trim()) unmatched.push(item.Path.trim());
      continue;
    }
    const k = playbackProgressKey(ent.root, ent.path);
    const prev = seen.get(k);
    if (ent.completed) {
      if (!prev || !prev.completed) seen.set(k, ent);
      watchedImported++;
    } else {
      if (!prev || ent.positionSec > prev.positionSec) {
        seen.set(k, ent);
        resumeImported++;
      }
    }
  }

  const entries = [...seen.values()];
  if (opts.replace) {
    await replacePlaybackProgressEntries(entries);
  } else if (entries.length > 0) {
    await mergePlaybackProgressEntries(entries);
  }

  return {
    imported: entries.length,
    skipped,
    resumeImported,
    watchedImported,
    playableRowsFromJellyfin: items.length,
    unmatchedSample: [...new Set(unmatched)].slice(0, 5),
  };
}

let watchPollTimer: ReturnType<typeof setInterval> | null = null;

/**
 * Poll Jellyfin's resumable + played items on an interval and merge newer `UserData` into the
 * local store (last-write-wins by `updatedAt`, same merge rule as manual PUTs).
 */
export function startJellyfinWatchPoll(
  intervalMs: number,
  opts: { maps: MediaPathMapEntry[]; roots: LibraryRootEntry[] }
): () => void {
  if (watchPollTimer) {
    clearInterval(watchPollTimer);
    watchPollTimer = null;
  }
  if (!jellyfinProgressPushConfigured() || intervalMs <= 0) {
    return () => {};
  }
  const tick = async () => {
    try {
      await importJellyfinResumeProgressToStore({
        replace: false,
        maps: opts.maps,
        roots: opts.roots,
      });
    } catch (e) {
      console.warn(
        "[Home Cinema] Jellyfin watch poll failed:",
        e instanceof Error ? e.message : e
      );
    }
  };
  watchPollTimer = setInterval(tick, intervalMs);
  void tick();
  return () => {
    if (watchPollTimer) {
      clearInterval(watchPollTimer);
      watchPollTimer = null;
    }
  };
}