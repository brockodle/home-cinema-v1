import { createHash, randomBytes } from "node:crypto";
import { spawn } from "node:child_process";
import { mkdir, readFile, unlink } from "node:fs/promises";
import path from "node:path";
import { tmpdir } from "node:os";
import { buildLibraryFileProbeHttpUrl } from "../audio-tags-ffprobe.js";
import {
  cachePosterBytes,
  findCachedPosterFileName,
  migrateCachedPosterToWebp,
  posterCacheDir,
} from "../poster-cache.js";
import { isFfmpegAvailable } from "../remux.js";

function posterKeyFromEmbedded(rootId: number, rel: string): string {
  return createHash("sha256")
    .update(`embedded-cover:${rootId}:${rel.replace(/\\/g, "/")}`, "utf8")
    .digest("hex");
}

/**
 * Extract embedded cover art (APIC / FLAC picture) via ffmpeg, cache in poster store as WebP.
 */
export async function tryExtractEmbeddedCoverLocalKey(
  rootId: number,
  rel: string
): Promise<string | null> {
  if (!isFfmpegAvailable()) return null;
  const url = buildLibraryFileProbeHttpUrl(rootId, rel);
  if (!url) return null;

  const hexKey = posterKeyFromEmbedded(rootId, rel);
  await mkdir(posterCacheDir(), { recursive: true });
  const existing = await findCachedPosterFileName(hexKey);
  if (existing?.endsWith(".webp")) return existing;
  if (existing) {
    const migrated = await migrateCachedPosterToWebp(hexKey);
    if (migrated) return migrated;
  }

  const tmp = path.join(
    tmpdir(),
    `hc-music-cover-${randomBytes(8).toString("hex")}.jpg`
  );

  const extracted = await new Promise<boolean>((resolve) => {
    const child = spawn(
      "ffmpeg",
      ["-y", "-i", url, "-an", "-vcodec", "copy", "-frames:v", "1", tmp],
      { stdio: ["ignore", "ignore", "pipe"], windowsHide: true }
    );
    let settled = false;
    const finish = (ok: boolean) => {
      if (settled) return;
      settled = true;
      clearTimeout(to);
      resolve(ok);
    };
    const to = setTimeout(() => {
      child.kill("SIGKILL");
      finish(false);
    }, 25_000);
    child.on("error", () => finish(false));
    child.on("close", (code) => finish(code === 0));
  });

  if (!extracted) {
    try {
      await unlink(tmp);
    } catch {
      /* ignore */
    }
    return null;
  }

  try {
    const buf = await readFile(tmp);
    if (buf.length < 256) return null;
    return cachePosterBytes(hexKey, buf, { sourceExt: "jpg" });
  } catch {
    return null;
  } finally {
    try {
      await unlink(tmp);
    } catch {
      /* ignore */
    }
  }
}
