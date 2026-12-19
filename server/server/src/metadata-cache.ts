import { createHash } from "node:crypto";
import { mkdir, readFile, readdir, rename, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { alternateMetadataCacheKey } from "./library-catalog-path.js";
import {
  getSqliteCatalogStoreSync,
  isSqliteCatalogStoreEnabled,
} from "./catalog-store/index.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

type CacheShape = {
  version: 1;
  entries: Record<string, unknown>;
};

function legacyMonolithicPath(): string {
  const fromEnv = (process.env.METADATA_CACHE_FILE ?? "").trim();
  if (fromEnv) return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  return path.join(__dirname, "..", "data", "metadata-cache.json");
}

/** When `METADATA_CACHE_FILE` is set to a `.json` path, keep legacy single-file behavior. */
function useMonolithicJson(): boolean {
  const fromEnv = (process.env.METADATA_CACHE_FILE ?? "").trim();
  return fromEnv.length > 0 && fromEnv.toLowerCase().endsWith(".json");
}

function shardsDirectory(): string {
  const fromEnv = (process.env.METADATA_CACHE_SHARD_DIR ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "metadata-cache.d");
}

function shardIdForKey(key: string): string {
  return createHash("sha256").update(key, "utf8").digest("hex").slice(0, 2);
}

/* ---------- monolithic (legacy) ---------- */

let monoMemory: CacheShape = { version: 1, entries: {} };
let monoLoaded = false;
let monoWriteTimer: ReturnType<typeof setTimeout> | null = null;

async function monoEnsureLoaded(): Promise<void> {
  if (monoLoaded) return;
  monoLoaded = true;
  const p = legacyMonolithicPath();
  try {
    const raw = await readFile(p, "utf8");
    const j = JSON.parse(raw) as CacheShape;
    if (j && typeof j.entries === "object") {
      monoMemory = { version: 1, entries: j.entries };
    }
  } catch {
    monoMemory = { version: 1, entries: {} };
  }
}

function monoSchedulePersist(): void {
  if (monoWriteTimer) clearTimeout(monoWriteTimer);
  monoWriteTimer = setTimeout(() => {
    monoWriteTimer = null;
    void monoPersistNow();
  }, 400);
}

async function monoPersistNow(): Promise<void> {
  const p = legacyMonolithicPath();
  await mkdir(path.dirname(p), { recursive: true });
  await writeFile(p, JSON.stringify(monoMemory), "utf8");
}

/* ---------- sharded ---------- */

let shardInit = false;
let shardMigrated = false;
const shardOpen = new Map<string, Record<string, unknown>>();
const shardDirty = new Set<string>();
let shardWriteTimer: ReturnType<typeof setTimeout> | null = null;

async function shardMigrateFromLegacyIfNeeded(): Promise<void> {
  if (shardMigrated) return;
  shardMigrated = true;
  const dir = shardsDirectory();
  try {
    const names = await readdir(dir);
    if (names.some((n) => /^[0-9a-f]{2}\.json$/i.test(n))) return;
  } catch {
    /* dir missing */
  }

  const legacy = path.join(__dirname, "..", "data", "metadata-cache.json");
  let raw: string;
  try {
    raw = await readFile(legacy, "utf8");
  } catch {
    return;
  }
  let j: CacheShape;
  try {
    j = JSON.parse(raw) as CacheShape;
  } catch {
    return;
  }
  if (!j?.entries || typeof j.entries !== "object") return;

  await mkdir(shardsDirectory(), { recursive: true });
  const byShard = new Map<string, Record<string, unknown>>();
  for (const [k, v] of Object.entries(j.entries)) {
    const sid = shardIdForKey(k);
    let b = byShard.get(sid);
    if (!b) {
      b = {};
      byShard.set(sid, b);
    }
    b[k] = v;
  }
  for (const [sid, ent] of byShard) {
    await writeFile(
      path.join(shardsDirectory(), `${sid}.json`),
      JSON.stringify({ version: 1, entries: ent } satisfies CacheShape),
      "utf8"
    );
  }
  try {
    await rename(legacy, `${legacy}.migrated.${Date.now()}`);
  } catch {
    /* ignore */
  }
}

async function shardEnsureInit(): Promise<void> {
  if (shardInit) return;
  shardInit = true;
  await shardMigrateFromLegacyIfNeeded();
}

async function shardLoadBucket(shard: string): Promise<Record<string, unknown>> {
  let b = shardOpen.get(shard);
  if (b) return b;
  await shardEnsureInit();
  const fp = path.join(shardsDirectory(), `${shard}.json`);
  try {
    const raw = await readFile(fp, "utf8");
    const j = JSON.parse(raw) as CacheShape;
    b =
      j && typeof j.entries === "object"
        ? { ...j.entries }
        : {};
  } catch {
    b = {};
  }
  shardOpen.set(shard, b);
  return b;
}

function shardSchedulePersist(): void {
  if (shardWriteTimer) clearTimeout(shardWriteTimer);
  shardWriteTimer = setTimeout(() => {
    shardWriteTimer = null;
    void shardPersistNow();
  }, 400);
}

async function shardPersistNow(): Promise<void> {
  const dir = shardsDirectory();
  await mkdir(dir, { recursive: true });
  const ids = [...shardDirty];
  shardDirty.clear();
  for (const sid of ids) {
    const b = shardOpen.get(sid);
    if (!b) continue;
    await writeFile(
      path.join(dir, `${sid}.json`),
      JSON.stringify({ version: 1, entries: b } satisfies CacheShape),
      "utf8"
    );
  }
}

/* ---------- public API ---------- */

export async function metadataCacheGet<T>(key: string): Promise<T | null> {
  const direct = await metadataCacheGetExact<T>(key);
  if (direct != null) return direct;
  const alt = alternateMetadataCacheKey(key);
  if (alt == null || alt === key) return null;
  return metadataCacheGetExact<T>(alt);
}

async function metadataCacheGetExact<T>(key: string): Promise<T | null> {
  if (isSqliteCatalogStoreEnabled()) {
    const store = getSqliteCatalogStoreSync();
    const v = store?.getMetadata(key);
    if (v != null) return v as T;
  }
  if (useMonolithicJson()) {
    await monoEnsureLoaded();
    const v = monoMemory.entries[key];
    return (v ?? null) as T | null;
  }
  const sid = shardIdForKey(key);
  const bucket = await shardLoadBucket(sid);
  const v = bucket[key];
  return (v ?? null) as T | null;
}

export async function metadataCacheSet(key: string, value: unknown): Promise<void> {
  if (isSqliteCatalogStoreEnabled()) {
    getSqliteCatalogStoreSync()?.setMetadata(key, value);
    return;
  }
  if (useMonolithicJson()) {
    await monoEnsureLoaded();
    monoMemory.entries[key] = value;
    monoSchedulePersist();
    return;
  }
  const sid = shardIdForKey(key);
  const bucket = await shardLoadBucket(sid);
  bucket[key] = value;
  shardDirty.add(sid);
  shardSchedulePersist();
}

export async function metadataCacheDelete(key: string): Promise<void> {
  if (isSqliteCatalogStoreEnabled()) {
    getSqliteCatalogStoreSync()?.deleteMetadata(key);
    return;
  }
  if (useMonolithicJson()) {
    await monoEnsureLoaded();
    if (key in monoMemory.entries) {
      delete monoMemory.entries[key];
      monoSchedulePersist();
    }
    return;
  }
  const sid = shardIdForKey(key);
  const bucket = await shardLoadBucket(sid);
  if (key in bucket) {
    delete bucket[key];
    shardDirty.add(sid);
    shardSchedulePersist();
  }
}

/** Test-only: reset in-memory cache singleton between test files. */
export function resetMetadataCacheForTests(): void {
  monoMemory = { version: 1, entries: {} };
  monoLoaded = false;
  if (monoWriteTimer) {
    clearTimeout(monoWriteTimer);
    monoWriteTimer = null;
  }
  shardInit = false;
  shardMigrated = false;
  shardOpen.clear();
  shardDirty.clear();
  if (shardWriteTimer) {
    clearTimeout(shardWriteTimer);
    shardWriteTimer = null;
  }
}
