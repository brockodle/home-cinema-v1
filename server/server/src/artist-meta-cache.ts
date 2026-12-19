import { mkdir, readFile, readdir, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export type CachedArtistMeta = {
  artistMbid: string;
  imageUrl: string | null;
  posterLocalKey: string | null;
  description: string | null;
  updatedAt: string;
};

function legacyMonolithicPath(): string {
  const fromEnv = (process.env.ARTIST_META_CACHE_FILE ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  const cwd = process.cwd();
  const isServerCwd = path.basename(cwd) === "server";
  return isServerCwd
    ? path.join(cwd, "data", "artist-meta-cache.json")
    : path.join(cwd, "server", "data", "artist-meta-cache.json");
}

function useMonolithicJson(): boolean {
  const fromEnv = (process.env.ARTIST_META_CACHE_FILE ?? "").trim();
  return fromEnv.length > 0 && fromEnv.toLowerCase().endsWith(".json");
}

function shardsDirectory(): string {
  const fromEnv = (process.env.ARTIST_META_CACHE_SHARD_DIR ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "artist-meta-cache.d");
}

function shardFilePath(artistMbid: string): string {
  return path.join(shardsDirectory(), `${artistMbid.trim().toLowerCase()}.json`);
}

let monoStore: Record<string, CachedArtistMeta> = {};
let monoLoaded = false;

async function monoEnsureLoaded(): Promise<void> {
  if (monoLoaded) return;
  monoLoaded = true;
  try {
    const raw = await readFile(legacyMonolithicPath(), "utf8");
    const j = JSON.parse(raw) as unknown;
    if (j && typeof j === "object" && !Array.isArray(j)) {
      monoStore = j as Record<string, CachedArtistMeta>;
    }
  } catch {
    monoStore = {};
  }
}

async function monoPersist(): Promise<void> {
  const fp = legacyMonolithicPath();
  await mkdir(path.dirname(fp), { recursive: true });
  await writeFile(fp, JSON.stringify(monoStore, null, 2), "utf8");
}

let shardMigrated = false;

async function migrateMonolithicToShardsIfNeeded(): Promise<void> {
  if (shardMigrated) return;
  shardMigrated = true;
  const dir = shardsDirectory();
  try {
    const names = await readdir(dir);
    if (names.some((n) => n.endsWith(".json"))) return;
  } catch {
    /* dir missing */
  }
  await monoEnsureLoaded();
  const entries = Object.entries(monoStore);
  if (entries.length === 0) return;
  await mkdir(dir, { recursive: true });
  for (const [k, meta] of entries) {
    const fp = shardFilePath(k);
    try {
      await writeFile(fp, JSON.stringify(meta, null, 2), "utf8");
    } catch {
      /* best effort */
    }
  }
}

function normalizeCached(raw: unknown, artistMbid: string): CachedArtistMeta | null {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
  const o = raw as Record<string, unknown>;
  const imageUrl =
    typeof o.imageUrl === "string" && o.imageUrl.trim().length > 0
      ? o.imageUrl.trim()
      : null;
  const posterLocalKey =
    typeof o.posterLocalKey === "string" && o.posterLocalKey.trim().length > 0
      ? o.posterLocalKey.trim()
      : null;
  const description =
    typeof o.description === "string" && o.description.trim().length > 0
      ? o.description.trim()
      : null;
  const updatedAt =
    typeof o.updatedAt === "string" && o.updatedAt.trim().length > 0
      ? o.updatedAt.trim()
      : new Date().toISOString();
  return {
    artistMbid,
    imageUrl,
    posterLocalKey,
    description,
    updatedAt,
  };
}

export async function getCachedArtistMeta(
  artistMbid: string
): Promise<CachedArtistMeta | null> {
  const k = artistMbid.trim().toLowerCase();
  if (!/^[0-9a-f-]{36}$/.test(k)) return null;

  if (useMonolithicJson()) {
    await monoEnsureLoaded();
    const hit = monoStore[k];
    return hit ? normalizeCached(hit, k) : null;
  }

  await migrateMonolithicToShardsIfNeeded();
  try {
    const raw = await readFile(shardFilePath(k), "utf8");
    return normalizeCached(JSON.parse(raw), k);
  } catch {
    return null;
  }
}

export async function upsertCachedArtistMeta(
  meta: CachedArtistMeta
): Promise<void> {
  const k = meta.artistMbid.trim().toLowerCase();
  if (!/^[0-9a-f-]{36}$/.test(k)) return;
  const full: CachedArtistMeta = {
    ...meta,
    artistMbid: k,
    updatedAt: meta.updatedAt || new Date().toISOString(),
  };

  if (useMonolithicJson()) {
    await monoEnsureLoaded();
    monoStore[k] = full;
    await monoPersist();
    return;
  }

  const dir = shardsDirectory();
  await mkdir(dir, { recursive: true });
  await writeFile(shardFilePath(k), JSON.stringify(full, null, 2), "utf8");
}

export async function deleteCachedArtistMeta(artistMbid: string): Promise<void> {
  const k = artistMbid.trim().toLowerCase();
  if (!/^[0-9a-f-]{36}$/.test(k)) return;
  if (useMonolithicJson()) {
    await monoEnsureLoaded();
    delete monoStore[k];
    await monoPersist();
    return;
  }
  try {
    const { unlink } = await import("node:fs/promises");
    await unlink(shardFilePath(k));
  } catch {
    /* missing */
  }
}
