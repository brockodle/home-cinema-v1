import { isAudioFile, isVideoFile } from "./parse-media-name.js";
import {
  ensurePosterCached,
  isLibrarySmbFileHttpImageUrl,
} from "./poster-cache.js";
import {
  ffprobeHttpDurationSecondsAsync,
} from "./remux.js";
import type { LibraryRootEntry } from "./library-config.js";
import { absolutizeTvdbArtworkUrl, sanitizeTvdbSeriesLogoUrl } from "./tvdb-client.js";
import { buildLibraryFileProbeHttpUrl } from "./audio-tags-ffprobe.js";

const HYDRATE_IMAGE_CONCURRENCY = (() => {
  const raw = (process.env.METADATA_HYDRATE_IMAGE_CONCURRENCY ?? "").trim();
  const n = raw === "" ? NaN : Number(raw);
  if (Number.isFinite(n) && n >= 1 && n <= 16) return Math.floor(n);
  return 5;
})();

async function runTasksWithPool(
  tasks: readonly (() => Promise<void>)[],
  concurrency: number
): Promise<void> {
  if (tasks.length === 0) return;
  const n = Math.max(1, Math.min(concurrency, tasks.length));
  let next = 0;
  const worker = async () => {
    for (;;) {
      const i = next++;
      if (i >= tasks.length) break;
      await tasks[i]!();
    }
  };
  await Promise.all(Array.from({ length: n }, () => worker()));
}

/**
 * Download remote poster/backdrop/cast profile images into the poster cache dir
 * and set `*LocalKey` fields on [meta] (and nested cast rows).
 */
export async function hydrateMetaRemoteImages(
  meta: Record<string, unknown>
): Promise<void> {
  const top: Array<() => Promise<void>> = [];

  const posterLooksCacheable = (u: string): boolean => {
    const t = u.trim();
    if (isLibrarySmbFileHttpImageUrl(t)) return false;
    const s = t.toLowerCase();
    if (!/^https?:\/\//i.test(s)) return false;
    // Avoid caching arbitrary media endpoints; only treat obvious image URLs as posters.
    if (/\.(jpe?g|png|webp)(\?|#|$)/i.test(s)) return true;
    if (s.includes("/api/library/smb/file") && /\.(jpe?g|png|webp)(\?|#|$)/i.test(s)) {
      return true;
    }
    return false;
  };

  const poster = meta["posterUrl"];
  if (
    typeof poster === "string" &&
    posterLooksCacheable(poster) &&
    !meta["posterLocalKey"]
  ) {
    top.push(async () => {
      const fn = await ensurePosterCached(poster);
      if (fn) meta["posterLocalKey"] = fn;
    });
  }

  const backdrop = meta["backdropUrl"];
  if (
    typeof backdrop === "string" &&
    /^https?:\/\//i.test(backdrop) &&
    !meta["backdropLocalKey"]
  ) {
    top.push(async () => {
      const fn = await ensurePosterCached(backdrop);
      if (fn) meta["backdropLocalKey"] = fn;
    });
  }

  const logoRaw = meta["logoUrl"];
  const logo =
    typeof logoRaw === "string" ? sanitizeTvdbSeriesLogoUrl(logoRaw) : null;
  if (logo && !meta["logoLocalKey"]) {
    top.push(async () => {
      const fn = await ensurePosterCached(logo);
      if (fn) meta["logoLocalKey"] = fn;
    });
  } else if (typeof logoRaw === "string" && logoRaw.trim() && !logo) {
    delete meta["logoLocalKey"];
    delete meta["logoUrl"];
  }

  await runTasksWithPool(top, HYDRATE_IMAGE_CONCURRENCY);

  const nested: Array<() => Promise<void>> = [];

  const cast = meta["topCast"];
  if (Array.isArray(cast)) {
    for (const row of cast) {
      if (!row || typeof row !== "object") continue;
      const r = row as Record<string, unknown>;
      if (r["profileLocalKey"]) continue;
      const pu = r["profileUrl"];
      if (typeof pu === "string" && /^https?:\/\//i.test(pu)) {
        nested.push(async () => {
          const fn = await ensurePosterCached(pu);
          if (fn) r["profileLocalKey"] = fn;
        });
      }
    }
  }

  const sp = meta["seasonPosters"];
  if (Array.isArray(sp)) {
    for (const row of sp) {
      if (!row || typeof row !== "object") continue;
      const r = row as Record<string, unknown>;
      if (r["posterLocalKey"]) continue;
      const raw = r["posterUrl"];
      const u =
        typeof raw === "string" ? absolutizeTvdbArtworkUrl(raw) : null;
      if (u && typeof raw === "string" && raw.trim() !== u) {
        r["posterUrl"] = u;
      }
      if (u && !isLibrarySmbFileHttpImageUrl(u)) {
        nested.push(async () => {
          const fn = await ensurePosterCached(u);
          if (fn) r["posterLocalKey"] = fn;
        });
      }
    }
  }

  await runTasksWithPool(nested, HYDRATE_IMAGE_CONCURRENCY);
}

function readPositiveNumber(v: unknown): number | null {
  const n = Number(v);
  if (!Number.isFinite(n) || n <= 0) return null;
  return n;
}

/** ffprobe duration into [meta] when missing. */
export async function tryProbeVideoFileMeta(
  meta: Record<string, unknown>,
  entry: LibraryRootEntry,
  rel: string,
  baseFileName: string
): Promise<void> {
  const isVideo = isVideoFile(baseFileName);
  const isAudio = isAudioFile(baseFileName);
  if (!isVideo && !isAudio) return;

  const hasDuration = readPositiveNumber(meta["durationSec"]) != null;

  if (hasDuration) return;

  const url = buildLibraryFileProbeHttpUrl(entry.id, rel);
  if (!url) return;

  const d = await ffprobeHttpDurationSecondsAsync(url);
  if (d != null && d > 0) {
    meta["durationSec"] = d;
  }
}

/** @deprecated Use [tryProbeVideoFileMeta]. */
export async function tryProbeDurationForVideoMeta(
  meta: Record<string, unknown>,
  entry: LibraryRootEntry,
  rel: string,
  baseFileName: string
): Promise<void> {
  await tryProbeVideoFileMeta(meta, entry, rel, baseFileName);
}
