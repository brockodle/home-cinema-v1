import { createHash, randomBytes } from "node:crypto";
import { spawnSync } from "node:child_process";
import {
  access,
  mkdir,
  readFile,
  readdir,
  rename,
  unlink,
  writeFile,
} from "node:fs/promises";
import {
  readFileSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { constants } from "node:fs";
import { tmpdir } from "node:os";
import type { Readable } from "node:stream";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import { isMetadataExternalFetchBlocked } from "./metadata-external-fetch-gate.js";
import { isFfmpegAvailable } from "./remux.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

const inflight = new Map<string, Promise<string | null>>();

const LEGACY_EXTS = ["jpg", "jpeg", "png", "webp"] as const;

export function posterCacheDir(): string {
  const fromEnv = (process.env.POSTER_CACHE_DIR ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv) ? fromEnv : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "posters");
}

/** `true` for `hex64.ext` with a small allowlist of extensions. */
export function isSafePosterCacheName(name: string): boolean {
  return /^[a-f0-9]{64}\.(jpg|jpeg|png|webp)$/i.test(name) && !name.includes("..");
}

export function posterCacheAbsolutePath(fileName: string): string {
  return path.join(posterCacheDir(), fileName);
}

/** Prefer `.webp` local keys when rewriting catalog/metadata references. */
export function webpLocalKeyFromAny(localKey: string): string {
  const t = localKey.trim();
  if (!isSafePosterCacheName(t)) return t;
  return `${t.replace(/\.(jpg|jpeg|png|webp)$/i, "")}.webp`;
}

function posterWebpDisabled(): boolean {
  const v = (process.env.POSTER_WEBP_DISABLE ?? "").trim().toLowerCase();
  return v === "1" || v === "true" || v === "yes";
}

function posterWebpQuality(): number {
  const n = Number((process.env.POSTER_WEBP_QUALITY ?? "82").trim());
  if (!Number.isFinite(n)) return 82;
  return Math.min(100, Math.max(40, Math.floor(n)));
}

function posterWebpMaxEdge(): number {
  const n = Number((process.env.POSTER_WEBP_MAX_EDGE ?? "1280").trim());
  if (!Number.isFinite(n) || n < 256) return 1280;
  return Math.min(4096, Math.floor(n));
}

function bufferLooksLikeWebp(buf: Buffer): boolean {
  return (
    buf.length >= 12 &&
    buf[0] === 0x52 &&
    buf[1] === 0x49 &&
    buf[2] === 0x46 &&
    buf[3] === 0x46 &&
    buf[8] === 0x57 &&
    buf[9] === 0x45 &&
    buf[10] === 0x42 &&
    buf[11] === 0x50
  );
}

/**
 * Encode arbitrary image bytes to WebP via ffmpeg (libwebp).
 * Returns null when ffmpeg is missing or encode fails.
 */
export function encodeImageBufferToWebp(
  input: Buffer,
  opts?: { maxEdge?: number; quality?: number }
): Buffer | null {
  if (!isFfmpegAvailable()) return null;
  if (input.length < 32) return null;
  const maxEdge = opts?.maxEdge ?? posterWebpMaxEdge();
  const quality = opts?.quality ?? posterWebpQuality();
  const id = randomBytes(8).toString("hex");
  const tmpIn = path.join(tmpdir(), `hc-poster-in-${id}.img`);
  const tmpOut = path.join(tmpdir(), `hc-poster-out-${id}.webp`);
  try {
    writeFileSync(tmpIn, input);
    const vf = `scale='min(${maxEdge}\\,iw)':-2:flags=lanczos`;
    const r = spawnSync(
      "ffmpeg",
      [
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-i",
        tmpIn,
        "-frames:v",
        "1",
        "-vf",
        vf,
        "-c:v",
        "libwebp",
        "-quality",
        String(quality),
        "-compression_level",
        "4",
        tmpOut,
      ],
      { encoding: "utf8", timeout: 60_000, maxBuffer: 4 * 1024 * 1024 }
    );
    if (r.status !== 0) return null;
    const out = readFileSync(tmpOut);
    if (out.length < 32 || !bufferLooksLikeWebp(out)) return null;
    return out;
  } catch {
    return null;
  } finally {
    try {
      unlinkSync(tmpIn);
    } catch {
      /* ignore */
    }
    try {
      unlinkSync(tmpOut);
    } catch {
      /* ignore */
    }
  }
}

async function fileExists(filePath: string): Promise<boolean> {
  try {
    await access(filePath, constants.F_OK);
    return true;
  } catch {
    return false;
  }
}

/** Find an existing cache file for hex key; prefers `.webp`. */
export async function findCachedPosterFileName(
  hexKey: string
): Promise<string | null> {
  const dir = posterCacheDir();
  const webp = `${hexKey}.webp`;
  if (await fileExists(path.join(dir, webp))) return webp;
  for (const ext of LEGACY_EXTS) {
    if (ext === "webp") continue;
    const fn = `${hexKey}.${ext}`;
    if (await fileExists(path.join(dir, fn))) return fn;
  }
  return null;
}

async function unlinkQuiet(filePath: string): Promise<void> {
  try {
    await unlink(filePath);
  } catch {
    /* ignore */
  }
}

/**
 * Write poster bytes as `{hex}.webp` (converting when needed). Falls back to
 * original extension only when WebP encode is disabled/unavailable.
 */
export async function cachePosterBytes(
  hexKey: string,
  buf: Buffer,
  opts?: { sourceExt?: "jpg" | "png" | "webp" }
): Promise<string | null> {
  if (buf.length < 32 || buf.length > 15 * 1024 * 1024) return null;
  const dir = posterCacheDir();
  await mkdir(dir, { recursive: true });

  const existing = await findCachedPosterFileName(hexKey);
  if (existing?.endsWith(".webp")) return existing;

  let webpBuf: Buffer | null = null;
  if (!posterWebpDisabled()) {
    if (bufferLooksLikeWebp(buf) && buf.length <= 15 * 1024 * 1024) {
      // Already WebP — optionally re-encode if huge; keep as-is under budget.
      webpBuf = buf;
    } else {
      webpBuf = encodeImageBufferToWebp(buf);
    }
  }

  if (webpBuf) {
    const fileName = `${hexKey}.webp`;
    const full = path.join(dir, fileName);
    const tmp = `${full}.${randomBytes(4).toString("hex")}.tmp`;
    await writeFile(tmp, webpBuf);
    await rename(tmp, full);
    // Dispose legacy siblings.
    for (const ext of LEGACY_EXTS) {
      if (ext === "webp") continue;
      await unlinkQuiet(path.join(dir, `${hexKey}.${ext}`));
    }
    return fileName;
  }

  // Fallback: store original bytes.
  const ext = opts?.sourceExt ?? "jpg";
  const fileName = `${hexKey}.${ext}`;
  await writeFile(path.join(dir, fileName), buf);
  return fileName;
}

/**
 * If a legacy jpg/png exists for [hexKey], convert to webp and delete the legacy file.
 * Returns the webp filename when successful (or already webp).
 */
export async function migrateCachedPosterToWebp(
  hexKey: string
): Promise<string | null> {
  const dir = posterCacheDir();
  const webpName = `${hexKey}.webp`;
  const webpPath = path.join(dir, webpName);
  if (await fileExists(webpPath)) {
    for (const ext of LEGACY_EXTS) {
      if (ext === "webp") continue;
      await unlinkQuiet(path.join(dir, `${hexKey}.${ext}`));
    }
    return webpName;
  }
  for (const ext of LEGACY_EXTS) {
    if (ext === "webp") continue;
    const fn = `${hexKey}.${ext}`;
    const fp = path.join(dir, fn);
    if (!(await fileExists(fp))) continue;
    const buf = await readFile(fp);
    const out = await cachePosterBytes(hexKey, buf, {
      sourceExt: ext === "jpeg" ? "jpg" : ext,
    });
    return out;
  }
  return null;
}

export async function readPosterBytes(
  fileName: string
): Promise<{ body: Buffer; contentType: string } | null> {
  if (!isSafePosterCacheName(fileName)) return null;
  const dir = posterCacheDir();
  const base = path.resolve(dir);

  const tryRead = async (
    name: string
  ): Promise<{ body: Buffer; contentType: string } | null> => {
    const full = posterCacheAbsolutePath(name);
    const resolved = path.resolve(full);
    if (!resolved.startsWith(base + path.sep) && resolved !== base) return null;
    try {
      const body = await readFile(resolved);
      const ext = path.extname(name).toLowerCase();
      const contentType =
        ext === ".png"
          ? "image/png"
          : ext === ".webp"
            ? "image/webp"
            : "image/jpeg";
      return { body, contentType };
    } catch {
      return null;
    }
  };

  const hex = fileName.replace(/\.(jpg|jpeg|png|webp)$/i, "").toLowerCase();
  const wantLegacy =
    /\.(jpg|jpeg|png)$/i.test(fileName) && /^[a-f0-9]{64}$/i.test(hex);

  // Prefer WebP: convert leftover jpg/png on read, then serve `.webp`.
  if (wantLegacy && !posterWebpDisabled()) {
    const migrated = await migrateCachedPosterToWebp(hex);
    if (migrated) {
      const webp = await tryRead(migrated);
      if (webp) return webp;
    }
  }

  const direct = await tryRead(fileName);
  if (direct) return direct;

  // Catalog still points at `.jpg` after a prior migrate — serve `.webp`.
  if (/^[a-f0-9]{64}$/i.test(hex)) {
    const webpHit = await tryRead(`${hex}.webp`);
    if (webpHit) return webpHit;
    const migrated = await migrateCachedPosterToWebp(hex);
    if (migrated) return tryRead(migrated);
  }
  return null;
}

function extFromContentType(ct: string): "jpg" | "png" | "webp" {
  const c = ct.toLowerCase();
  if (c.includes("png")) return "png";
  if (c.includes("webp")) return "webp";
  return "jpg";
}

function posterKeyFromUrl(remoteUrl: string): string {
  return createHash("sha256").update(remoteUrl.trim(), "utf8").digest("hex");
}

/**
 * True for our own `GET /api/library/smb/file?root=&path=…cover.jpg` URLs used as music folder art.
 * Never HTTP-fetch these inside the server process — it deadlocks SMB under catalog concurrency
 * and can stall for minutes (client sees "connection reset" / timeouts).
 */
export function isLibrarySmbFileHttpImageUrl(url: string): boolean {
  return parseLibrarySmbFileHttpImageUrl(url) != null;
}

/** Parse loopback `GET /api/library/smb/file?root=&path=` poster URLs. */
export function parseLibrarySmbFileHttpImageUrl(
  url: string
): { rootId: number; relPath: string } | null {
  try {
    const u = new URL(url.trim());
    const p = u.pathname.toLowerCase();
    if (!p.includes("api/library/smb/file") && !p.includes("api/library/file")) return null;
    const rootRaw = u.searchParams.get("root");
    const rel = (u.searchParams.get("path") ?? "").trim();
    if (!rootRaw?.trim() || !rel) return null;
    const rootId = Number(rootRaw);
    if (!Number.isFinite(rootId) || rootId < 0) return null;
    if (!/\.(jpe?g|png|webp)$/i.test(rel)) return null;
    return { rootId: Math.floor(rootId), relPath: rel };
  } catch {
    return null;
  }
}

function posterKeyFromLibraryFile(rootId: number, relPath: string): string {
  return createHash("sha256")
    .update(`library-file:${rootId}:${relPath.replace(/\\/g, "/")}`, "utf8")
    .digest("hex");
}

function extFromFileName(fileName: string): "jpg" | "png" | "webp" {
  const n = fileName.trim().toLowerCase();
  if (n.endsWith(".png")) return "png";
  if (n.endsWith(".webp")) return "webp";
  return "jpg";
}

async function readStreamFully(stream: Readable): Promise<Buffer> {
  const chunks: Buffer[] = [];
  for await (const chunk of stream) {
    chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
  }
  return Buffer.concat(chunks);
}

/**
 * Read album folder art from the library (SMB/SSH/local) into the poster cache.
 * Avoids loopback HTTP self-fetch deadlocks during catalog enrich.
 */
export async function ensurePosterCachedFromLibraryFile(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  artRel: string
): Promise<string | null> {
  const rel = artRel.replace(/\\/g, "/").trim();
  if (!rel || !/\.(jpe?g|png|webp)$/i.test(rel)) return null;

  const hexKey = posterKeyFromLibraryFile(entry.id, rel);
  const dir = posterCacheDir();
  await mkdir(dir, { recursive: true });

  const hit = await findCachedPosterFileName(hexKey);
  if (hit?.endsWith(".webp")) return hit;
  if (hit) {
    const migrated = await migrateCachedPosterToWebp(hexKey);
    if (migrated) return migrated;
  }

  const inflightKey = `lib:${entry.id}:${rel}`;
  const existing = inflight.get(inflightKey);
  if (existing) return existing;

  const p = (async () => {
    try {
      const target = libraryPathToTargetEntry(entry, rel);
      const stream = await storage.getReadStream(target);
      const buf = await readStreamFully(stream);
      if (buf.length < 32 || buf.length > 15 * 1024 * 1024) return null;
      return cachePosterBytes(hexKey, buf, {
        sourceExt: extFromFileName(path.basename(rel)),
      });
    } catch {
      return null;
    }
  })().finally(() => {
    inflight.delete(inflightKey);
  });
  inflight.set(inflightKey, p);
  return p;
}

/** Cache a loopback library SMB file URL when [rootsById] is available. */
export async function ensurePosterCachedFromLibraryUrl(
  storage: LibraryStoragePool,
  rootsById: ReadonlyMap<number, LibraryRootEntry>,
  posterUrl: string
): Promise<string | null> {
  const parsed = parseLibrarySmbFileHttpImageUrl(posterUrl);
  if (!parsed) return null;
  const entry = rootsById.get(parsed.rootId);
  if (!entry) return null;
  return ensurePosterCachedFromLibraryFile(storage, entry, parsed.relPath);
}

async function downloadPosterOnce(
  remoteUrl: string,
  hexKey: string
): Promise<string | null> {
  if (isMetadataExternalFetchBlocked()) {
    return null;
  }
  if (isLibrarySmbFileHttpImageUrl(remoteUrl)) {
    return null;
  }
  const dir = posterCacheDir();
  await mkdir(dir, { recursive: true });

  const hit = await findCachedPosterFileName(hexKey);
  if (hit?.endsWith(".webp")) return hit;
  if (hit) {
    const migrated = await migrateCachedPosterToWebp(hexKey);
    if (migrated) return migrated;
  }

  const timeoutMs = Math.min(
    120_000,
    Math.max(
      5_000,
      Number((process.env.POSTER_FETCH_TIMEOUT_MS ?? "25000").trim()) || 25_000
    )
  );

  const isWikimedia = (() => {
    try {
      const h = new URL(remoteUrl).hostname.toLowerCase();
      return h.endsWith(".wikimedia.org");
    } catch {
      return false;
    }
  })();

  let res: Response | null = null;
  const attempts = isWikimedia ? 3 : 1;
  for (let attempt = 0; attempt < attempts; attempt++) {
    if (attempt > 0) {
      await new Promise((r) => setTimeout(r, 400 * attempt));
    }
    try {
      res = await fetch(remoteUrl, {
        redirect: "follow",
        signal: AbortSignal.timeout(timeoutMs),
        headers: {
          "User-Agent": isWikimedia
            ? "HomeCinema/1.0 (https://github.com/homecinema; poster cache)"
            : "HomeCinema/1.0 (poster cache)",
          Accept: "image/*,*/*;q=0.8",
        },
      });
    } catch {
      res = null;
    }
    if (res?.ok) break;
    if (res?.status !== 429) break;
  }
  if (!res?.ok) return null;

  const buf = Buffer.from(await res.arrayBuffer());
  if (buf.length < 32 || buf.length > 15 * 1024 * 1024) return null;

  return cachePosterBytes(hexKey, buf, {
    sourceExt: extFromContentType(res.headers.get("content-type") ?? ""),
  });
}

/**
 * Ensures [remoteUrl] is stored under the poster cache directory.
 * Returns the cache file name (e.g. `hex.webp`) or null on failure.
 * Deduplicates concurrent downloads for the same URL.
 */
export function ensurePosterCached(remoteUrl: string): Promise<string | null> {
  const trimmed = remoteUrl.trim();
  if (!/^https?:\/\//i.test(trimmed)) return Promise.resolve(null);

  const hexKey = posterKeyFromUrl(trimmed);
  const existing = inflight.get(hexKey);
  if (existing) return existing;

  const p = downloadPosterOnce(trimmed, hexKey).finally(() => {
    inflight.delete(hexKey);
  });
  inflight.set(hexKey, p);
  return p;
}

export type PosterWebpMigrateStats = {
  scanned: number;
  converted: number;
  alreadyWebp: number;
  failed: number;
  deletedLegacy: number;
};

/**
 * Convert every legacy jpg/png under the poster cache to webp and delete originals.
 */
export async function migrateAllPosterCacheToWebp(): Promise<PosterWebpMigrateStats> {
  const dir = posterCacheDir();
  await mkdir(dir, { recursive: true });
  const stats: PosterWebpMigrateStats = {
    scanned: 0,
    converted: 0,
    alreadyWebp: 0,
    failed: 0,
    deletedLegacy: 0,
  };
  let entries: string[] = [];
  try {
    entries = await readdir(dir);
  } catch {
    return stats;
  }
  const hexSeen = new Set<string>();
  for (const name of entries) {
    if (!isSafePosterCacheName(name)) continue;
    stats.scanned++;
    const hex = name.replace(/\.(jpg|jpeg|png|webp)$/i, "").toLowerCase();
    if (hexSeen.has(hex)) continue;
    hexSeen.add(hex);
    const before = await findCachedPosterFileName(hex);
    const out = await migrateCachedPosterToWebp(hex);
    if (!out) {
      stats.failed++;
      continue;
    }
    if (before?.endsWith(".webp") && out.endsWith(".webp")) {
      stats.alreadyWebp++;
    } else if (out.endsWith(".webp")) {
      stats.converted++;
      stats.deletedLegacy++;
    }
  }
  return stats;
}
