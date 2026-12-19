import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import type { GameMetadata } from "./games-library-types.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export function gamesMetadataCacheKey(steamAppId: string): string {
  return `game:igdb:${steamAppId.trim()}`;
}

function cachePath(): string {
  const fromEnv = (process.env.GAMES_METADATA_CACHE_FILE ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  const cwd = process.cwd();
  const isServerCwd = path.basename(cwd) === "server";
  return isServerCwd
    ? path.join(cwd, "data", "games-metadata-cache.json")
    : path.join(cwd, "server", "data", "games-metadata-cache.json");
}

type CacheFile = {
  version: 1;
  entries: Record<string, GameMetadata>;
};

let memory: CacheFile = { version: 1, entries: {} };
let loaded = false;
let writeTimer: ReturnType<typeof setTimeout> | null = null;

async function ensureLoaded(): Promise<void> {
  if (loaded) return;
  loaded = true;
  try {
    const raw = await readFile(cachePath(), "utf8");
    const j = JSON.parse(raw) as CacheFile;
    if (j?.entries && typeof j.entries === "object") {
      memory = { version: 1, entries: j.entries };
    }
  } catch {
    memory = { version: 1, entries: {} };
  }
}

function schedulePersist(): void {
  if (writeTimer) clearTimeout(writeTimer);
  writeTimer = setTimeout(() => {
    writeTimer = null;
    void persistNow();
  }, 400);
}

async function persistNow(): Promise<void> {
  const fp = cachePath();
  await mkdir(path.dirname(fp), { recursive: true });
  await writeFile(fp, JSON.stringify(memory, null, 2), "utf8");
}

export async function gamesMetadataGet(
  steamAppId: string
): Promise<GameMetadata | null> {
  await ensureLoaded();
  return memory.entries[steamAppId] ?? null;
}

export async function gamesMetadataSet(meta: GameMetadata): Promise<void> {
  await ensureLoaded();
  memory.entries[meta.steamAppId] = meta;
  schedulePersist();
}

export async function gamesMetadataDelete(steamAppId: string): Promise<void> {
  await ensureLoaded();
  delete memory.entries[steamAppId];
  schedulePersist();
}
