import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export type PlaybackProgressEntry = {
  root: number;
  path: string;
  positionSec: number;
  durationSec?: number | null;
  updatedAt: string;
  completed?: boolean;
  /** @deprecated Legacy Plex `ratingKey` linkage; kept read-only, ignored by Jellyfin sync. */
  plexRatingKey?: string | null;
  /** Jellyfin `Item.Id` when progress was imported from / synced with a Jellyfin server. */
  jellyfinItemId?: string | null;
};

type StoreFile = {
  entries: Record<string, PlaybackProgressEntry>;
};

let storeLock: Promise<void> = Promise.resolve();

function withPlaybackStoreLock<T>(fn: () => Promise<T>): Promise<T> {
  const run = storeLock.then(fn, fn);
  storeLock = run.then(
    () => undefined,
    () => undefined
  );
  return run;
}

function dataPath(): string {
  const fromEnv = (process.env.PLAYBACK_PROGRESS_FILE ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  // Default: store under the server's real working directory (not dist/),
  // so rebuilds/restarts do not wipe "Continue watching".
  const cwd = process.cwd();
  const isServerCwd = path.basename(cwd) === "server";
  return isServerCwd
    ? path.join(cwd, "data", "playback-progress.json")
    : path.join(cwd, "server", "data", "playback-progress.json");
}

function normPath(rel: string): string {
  return rel.replace(/\\/g, "/").replace(/^\/+/, "").trim();
}

export function playbackProgressKey(root: number, rel: string): string {
  return `${root}:${normPath(rel)}`;
}

async function readStoreUnlocked(): Promise<StoreFile> {
  const fp = dataPath();
  try {
    const raw = await readFile(fp, "utf-8");
    const j = JSON.parse(raw) as StoreFile;
    if (!j || typeof j.entries !== "object" || j.entries === null) {
      return { entries: {} };
    }
    return j;
  } catch {
    return { entries: {} };
  }
}

async function writeStoreUnlocked(store: StoreFile): Promise<void> {
  const fp = dataPath();
  await mkdir(path.dirname(fp), { recursive: true });
  await writeFile(fp, JSON.stringify(store, null, 2), "utf-8");
}

async function readStore(): Promise<StoreFile> {
  return readStoreUnlocked();
}

export async function listPlaybackProgress(opts?: {
  limit?: number;
  offset?: number;
}): Promise<PlaybackProgressEntry[]> {
  const { entries } = await readStore();
  const list = Object.values(entries);
  list.sort((a, b) => b.updatedAt.localeCompare(a.updatedAt));
  const offset = Math.max(0, Math.floor(opts?.offset ?? 0));
  const limitRaw = opts?.limit;
  if (limitRaw == null || !Number.isFinite(limitRaw)) {
    return offset > 0 ? list.slice(offset) : list;
  }
  const limit = Math.max(0, Math.floor(limitRaw));
  return list.slice(offset, offset + limit);
}

export async function getPlaybackProgress(
  root: number,
  rel: string
): Promise<PlaybackProgressEntry | null> {
  const { entries } = await readStore();
  const k = playbackProgressKey(root, rel);
  return entries[k] ?? null;
}

export async function renamePlaybackProgressPath(
  root: number,
  oldRel: string,
  newRel: string
): Promise<void> {
  await withPlaybackStoreLock(async () => {
    const oldK = playbackProgressKey(root, oldRel);
    const newK = playbackProgressKey(root, newRel);
    const store = await readStoreUnlocked();
    const ent = store.entries[oldK];
    if (!ent) return;
    delete store.entries[oldK];
    ent.path = normPath(newRel);
    store.entries[newK] = ent;
    await writeStoreUnlocked(store);
  });
}

export async function deletePlaybackProgress(
  root: number,
  rel: string
): Promise<void> {
  const p = normPath(String(rel ?? ""));
  if (!p) return;
  await withPlaybackStoreLock(async () => {
    const store = await readStoreUnlocked();
    const k = playbackProgressKey(root, p);
    if (!(k in store.entries)) return;
    delete store.entries[k];
    await writeStoreUnlocked(store);
  });
}

/** Remove every saved playback row (continue-watching / history). */
export async function clearAllPlaybackProgress(): Promise<void> {
  await withPlaybackStoreLock(async () => {
    await writeStoreUnlocked({ entries: {} });
  });
}

/** Replace the entire store in one write (e.g. Plex one-off import). */
export async function replacePlaybackProgressEntries(
  entries: PlaybackProgressEntry[]
): Promise<void> {
  await withPlaybackStoreLock(async () => {
    const entriesObj: Record<string, PlaybackProgressEntry> = {};
    for (const e of entries) {
      const p = normPath(e.path);
      const k = playbackProgressKey(e.root, p);
      entriesObj[k] = {
        ...e,
        path: p,
        updatedAt: e.updatedAt || new Date().toISOString(),
      };
    }
    await writeStoreUnlocked({ entries: entriesObj });
  });
}

/**
 * Merge remote (Jellyfin) progress into an existing local row.
 * `completed` is additive OR; `positionSec` uses the row with the newer `updatedAt`.
 */
export function mergePlaybackProgressRow(
  prev: PlaybackProgressEntry | undefined,
  incoming: PlaybackProgressEntry
): PlaybackProgressEntry {
  const p = normPath(incoming.path);
  const completed =
    incoming.completed === true || prev?.completed === true;

  const prevTs = prev?.updatedAt ?? "";
  const inTs = incoming.updatedAt || new Date().toISOString();
  const incomingNewer = !prev || inTs >= prevTs;

  const prevPos = prev?.positionSec ?? 0;
  const inPos = incoming.positionSec;
  const prevDur =
    prev?.durationSec != null && prev.durationSec > 0 ? prev.durationSec : null;
  const inDur =
    incoming.durationSec != null && incoming.durationSec > 0
      ? incoming.durationSec
      : null;
  const durationSec = prevDur ?? inDur;

  let positionSec = incomingNewer ? inPos : prevPos;
  if (completed && durationSec != null && durationSec > 0) {
    positionSec = durationSec;
  }

  const updatedAt =
    prevTs && inTs ? (inTs >= prevTs ? inTs : prevTs) : inTs || prevTs;

  const plexRatingKey =
    (incoming.plexRatingKey ?? "").trim() ||
    (prev?.plexRatingKey ?? "").trim() ||
    undefined;
  const jellyfinItemId =
    (incoming.jellyfinItemId ?? "").trim() ||
    (prev?.jellyfinItemId ?? "").trim() ||
    undefined;

  return {
    root: incoming.root,
    path: p,
    positionSec,
    durationSec,
    updatedAt,
    ...(completed ? { completed: true } : {}),
    ...(plexRatingKey ? { plexRatingKey } : {}),
    ...(jellyfinItemId ? { jellyfinItemId } : {}),
  };
}

/** Upsert rows without removing other keys (e.g. merge Plex resume into local progress). */
export async function mergePlaybackProgressEntries(
  entries: PlaybackProgressEntry[]
): Promise<void> {
  if (!entries.length) return;
  await withPlaybackStoreLock(async () => {
    const store = await readStoreUnlocked();
    for (const e of entries) {
      const p = normPath(e.path);
      const k = playbackProgressKey(e.root, p);
      store.entries[k] = mergePlaybackProgressRow(store.entries[k], {
        ...e,
        path: p,
      });
    }
    await writeStoreUnlocked(store);
  });
}

export async function putPlaybackProgress(
  patch: {
    root: number;
    path: string;
    positionSec: number;
    durationSec?: number | null;
    completed?: boolean;
    /** When true, clears a prior completed flag (rewatch). */
    clearCompleted?: boolean;
    /** Set to clear linkage: `null`. Omit to keep previous value when updating position. */
    plexRatingKey?: string | null;
    /** Set to clear linkage: `null`. Omit to keep previous value when updating position. */
    jellyfinItemId?: string | null;
  }
): Promise<PlaybackProgressEntry> {
  return withPlaybackStoreLock(async () => {
    const root = Math.floor(Number(patch.root));
    if (!Number.isFinite(root) || root < 0) {
      throw new Error("invalid_root");
    }
    const p = normPath(String(patch.path ?? ""));
    if (!p) {
      throw new Error("invalid_path");
    }
    const pos = Number(patch.positionSec);
    if (!Number.isFinite(pos) || pos < 0) {
      throw new Error("invalid_positionSec");
    }
    const durRaw = patch.durationSec as number | string | null | undefined;
    const durationSec =
      durRaw == null || durRaw === ""
        ? null
        : Number(durRaw);
    const store = await readStoreUnlocked();
    const k = playbackProgressKey(root, p);
    const prev = store.entries[k];

    let nextPlexKey: string | null | undefined;
    if (Object.prototype.hasOwnProperty.call(patch, "plexRatingKey")) {
      const raw = patch.plexRatingKey;
      nextPlexKey =
        raw == null || raw === "" ? null : String(raw).trim() || null;
    } else if (prev?.plexRatingKey) {
      nextPlexKey = prev.plexRatingKey;
    }

    let nextJellyfinItemId: string | null | undefined;
    if (Object.prototype.hasOwnProperty.call(patch, "jellyfinItemId")) {
      const raw = patch.jellyfinItemId;
      nextJellyfinItemId =
        raw == null || raw === "" ? null : String(raw).trim() || null;
    } else if (prev?.jellyfinItemId) {
      nextJellyfinItemId = prev.jellyfinItemId;
    }

    let positionSec = pos;
    const clearCompleted = patch.clearCompleted === true;
    // Mark-as-played and prior completed rows are not cleared by position-only PUTs.
    const completed = clearCompleted
      ? patch.completed === true
      : patch.completed === true || prev?.completed === true;
    const resolvedDur =
      durationSec != null && Number.isFinite(durationSec) && durationSec > 0
        ? durationSec
        : prev?.durationSec != null && prev.durationSec > 0
          ? prev.durationSec
          : null;
    if (completed && resolvedDur != null && resolvedDur > 0) {
      positionSec = resolvedDur;
    } else if (
      !clearCompleted &&
      prev?.completed === true &&
      prev.positionSec > positionSec
    ) {
      positionSec = prev.positionSec;
    }

    const entry: PlaybackProgressEntry = {
      root,
      path: p,
      positionSec,
      durationSec: resolvedDur,
      updatedAt: new Date().toISOString(),
      ...(completed ? { completed: true } : {}),
      ...(nextPlexKey !== undefined ? { plexRatingKey: nextPlexKey } : {}),
      ...(nextJellyfinItemId !== undefined
        ? { jellyfinItemId: nextJellyfinItemId }
        : {}),
    };
    store.entries[k] = entry;
    await writeStoreUnlocked(store);
    return entry;
  });
}
