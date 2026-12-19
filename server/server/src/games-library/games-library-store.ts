import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import type {
  GameInstalledRow,
  GameLibraryEntry,
  GameLibraryItem,
  GamesLibraryStoreFile,
} from "./games-library-types.js";
import type { GameMetadata } from "./games-library-types.js";
import { gamesMetadataGet } from "./games-metadata-cache.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

let storeLock: Promise<void> = Promise.resolve();

function withStoreLock<T>(fn: () => Promise<T>): Promise<T> {
  const run = storeLock.then(fn, fn);
  storeLock = run.then(
    () => undefined,
    () => undefined
  );
  return run;
}

function storePath(): string {
  const fromEnv = (process.env.GAMES_LIBRARY_FILE ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  const cwd = process.cwd();
  const isServerCwd = path.basename(cwd) === "server";
  return isServerCwd
    ? path.join(cwd, "data", "games-library.json")
    : path.join(cwd, "server", "data", "games-library.json");
}

async function readStoreUnlocked(): Promise<GamesLibraryStoreFile> {
  try {
    const raw = await readFile(storePath(), "utf8");
    const j = JSON.parse(raw) as GamesLibraryStoreFile;
    if (j?.entries && typeof j.entries === "object") return j;
  } catch {
    /* missing */
  }
  return { version: 1, updatedAt: new Date().toISOString(), entries: {} };
}

async function writeStoreUnlocked(store: GamesLibraryStoreFile): Promise<void> {
  const fp = storePath();
  await mkdir(path.dirname(fp), { recursive: true });
  store.updatedAt = new Date().toISOString();
  await writeFile(fp, JSON.stringify(store, null, 2), "utf8");
}

export function mergeGameMetadata(
  entry: GameLibraryEntry,
  meta: GameMetadata | null
): GameLibraryItem {
  const title = meta?.title?.trim() || entry.name;
  return {
    ...entry,
    title,
    summary: meta?.summary ?? null,
    genres: meta?.genres ?? [],
    releaseDate: meta?.releaseDate ?? null,
    platforms: meta?.platforms ?? [],
    companies: meta?.companies ?? [],
    coverUrl: meta?.coverUrl ?? null,
    heroUrl: meta?.heroUrl ?? null,
    posterLocalKey: meta?.posterLocalKey ?? null,
    heroLocalKey: meta?.heroLocalKey ?? null,
    metadataSource: meta?.source,
  };
}

export async function listGameLibraryEntries(): Promise<GameLibraryEntry[]> {
  return withStoreLock(async () => {
    const store = await readStoreUnlocked();
    return Object.values(store.entries).filter((e) => e.installed);
  });
}

export async function getGameLibraryEntry(
  steamAppId: string
): Promise<GameLibraryEntry | null> {
  return withStoreLock(async () => {
    const store = await readStoreUnlocked();
    return store.entries[steamAppId] ?? null;
  });
}

export async function listGameLibraryItems(): Promise<GameLibraryItem[]> {
  const entries = await listGameLibraryEntries();
  const items: GameLibraryItem[] = [];
  for (const entry of entries) {
    const meta = await gamesMetadataGet(entry.steamAppId);
    items.push(mergeGameMetadata(entry, meta));
  }
  items.sort((a, b) => a.title.localeCompare(b.title, undefined, { sensitivity: "base" }));
  return items;
}

export async function getGameLibraryItem(
  steamAppId: string
): Promise<GameLibraryItem | null> {
  const entry = await getGameLibraryEntry(steamAppId);
  if (!entry || !entry.installed) return null;
  const meta = await gamesMetadataGet(steamAppId);
  return mergeGameMetadata(entry, meta);
}

export async function syncInstalledGames(
  rows: GameInstalledRow[]
): Promise<{ upserted: number; removed: number }> {
  return withStoreLock(async () => {
    const store = await readStoreUnlocked();
    const now = new Date().toISOString();
    const seen = new Set<string>();
    let upserted = 0;

    for (const row of rows) {
      const id = String(row.steamAppId).trim();
      if (!id || !/^\d+$/.test(id)) continue;
      seen.add(id);
      const prev = store.entries[id];
      store.entries[id] = {
        steamAppId: id,
        name: row.name.trim() || prev?.name || `Steam ${id}`,
        installDir: row.installDir,
        installPath: row.installPath,
        libraryFolder: row.libraryFolder,
        stateFlags: row.stateFlags,
        installed: true,
        favorite: prev?.favorite ?? false,
        playCount: prev?.playCount ?? 0,
        lastLaunchedAt: prev?.lastLaunchedAt ?? null,
        metadataProbedAt: prev?.metadataProbedAt ?? null,
        metadataConfidence: prev?.metadataConfidence,
        syncedAt: now,
      };
      upserted++;
    }

    let removed = 0;
    for (const [id, entry] of Object.entries(store.entries)) {
      if (entry.installed && !seen.has(id)) {
        store.entries[id] = { ...entry, installed: false, syncedAt: now };
        removed++;
      }
    }

    await writeStoreUnlocked(store);
    return { upserted, removed };
  });
}

export async function recordGameLaunch(steamAppId: string): Promise<GameLibraryEntry | null> {
  return withStoreLock(async () => {
    const store = await readStoreUnlocked();
    const entry = store.entries[steamAppId];
    if (!entry) return null;
    const now = new Date().toISOString();
    store.entries[steamAppId] = {
      ...entry,
      playCount: (entry.playCount ?? 0) + 1,
      lastLaunchedAt: now,
      syncedAt: now,
    };
    await writeStoreUnlocked(store);
    return store.entries[steamAppId]!;
  });
}

export async function setGameFavorite(
  steamAppId: string,
  favorite: boolean
): Promise<GameLibraryEntry | null> {
  return withStoreLock(async () => {
    const store = await readStoreUnlocked();
    const entry = store.entries[steamAppId];
    if (!entry) return null;
    store.entries[steamAppId] = { ...entry, favorite };
    await writeStoreUnlocked(store);
    return store.entries[steamAppId]!;
  });
}

export async function patchGameMetadataProbe(
  steamAppId: string,
  confidence: number
): Promise<void> {
  return withStoreLock(async () => {
    const store = await readStoreUnlocked();
    const entry = store.entries[steamAppId];
    if (!entry) return;
    store.entries[steamAppId] = {
      ...entry,
      metadataProbedAt: new Date().toISOString(),
      metadataConfidence: confidence,
    };
    await writeStoreUnlocked(store);
  });
}
