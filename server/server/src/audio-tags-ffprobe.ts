/**
 * Read embedded tags from audio files via **ffprobe** (same stack as duration probes),
 * then merge with MusicBrainz so **tags are the primary** title/artist/album/genre and MB
 * fills gaps (poster, recording id, release-level data).
 *
 * Disable with `SMB_MUSIC_FFPROBE_TAGS=0`. Requires [getMediaProbeOrigin] (server loopback)
 * and ffmpeg/ffprobe on PATH — same as [ffprobeHttpDurationSeconds].
 */

import { spawn, spawnSync } from "node:child_process";
import path from "node:path";
import type { MusicBrainzTrackResolve } from "./musicbrainz-client.js";
import { getMediaProbeOrigin } from "./media-probe-origin.js";
import { isFfmpegAvailable } from "./remux.js";

export type EmbeddedAudioTags = {
  title?: string;
  artist?: string;
  album?: string;
  albumArtist?: string;
  genre?: string;
  trackNumber?: number;
};

function normTagKey(k: string): string {
  return k.trim().toLowerCase().replace(/\s+/g, "");
}

function pushTagObject(
  from: unknown,
  into: Map<string, string>,
  overwriteIfExists: boolean
): void {
  if (!from || typeof from !== "object") return;
  const o = from as Record<string, unknown>;
  for (const [k, v] of Object.entries(o)) {
    if (typeof v !== "string") continue;
    const t = v.trim();
    if (!t) continue;
    const nk = normTagKey(k);
    if (!overwriteIfExists && into.has(nk)) continue;
    into.set(nk, t);
  }
}

/** Parse ffprobe `-print_format json -show_format -show_streams` (exported for tests). */
export function extractEmbeddedTagsFromFfprobeRoot(j: unknown): EmbeddedAudioTags {
  if (!j || typeof j !== "object") return {};
  const root = j as Record<string, unknown>;
  const flat = new Map<string, string>();
  const fmt = root["format"];
  if (fmt && typeof fmt === "object") {
    const tags = (fmt as Record<string, unknown>)["tags"];
    pushTagObject(tags, flat, false);
  }
  const streams = root["streams"];
  if (Array.isArray(streams)) {
    for (const s of streams) {
      if (!s || typeof s !== "object") continue;
      const st = s as Record<string, unknown>;
      if (String(st["codec_type"] ?? "").toLowerCase() !== "audio") continue;
      pushTagObject(st["tags"], flat, true);
      break;
    }
  }

  const pick = (...aliases: string[]): string | undefined => {
    for (const a of aliases) {
      const v = flat.get(normTagKey(a));
      if (v?.trim()) return v.trim();
    }
    return undefined;
  };

  const pickTrackNumber = (): number | undefined => {
    const raw = pick(
      "track",
      "tracknumber",
      "trkn",
      "track number",
      "trackno",
      "track no",
      "tracknum",
      "track num"
    );
    if (!raw) return undefined;
    const m = /^\s*(\d{1,3})(?:\s*\/\s*\d{1,3})?\s*$/i.exec(raw);
    if (!m) return undefined;
    const n = Number(m[1]);
    if (!Number.isFinite(n) || n <= 0) return undefined;
    return Math.floor(n);
  };

  return {
    title: pick("title", "tit2", "titlesort", "song"),
    artist: pick("artist", "tpe1", "author", "performer"),
    album: pick("album", "talb"),
    albumArtist: pick("album artist", "albumartist", "tpe2", "band"),
    genre: pick("genre", "tcon", "style"),
    trackNumber: pickTrackNumber(),
  };
}

export function embeddedTagsLookUsable(t: EmbeddedAudioTags): boolean {
  const ok = (s?: string) => Boolean(s?.trim());
  return (
    ok(t.title) ||
    ok(t.artist) ||
    ok(t.album) ||
    ok(t.albumArtist) ||
    ok(t.genre) ||
    (t.trackNumber != null && Number.isFinite(t.trackNumber) && t.trackNumber > 0)
  );
}

export function buildLibraryFileProbeHttpUrl(
  rootId: number,
  rel: string
): string | null {
  const origin = getMediaProbeOrigin();
  if (!origin) return null;
  const qs = new URLSearchParams();
  qs.set("root", String(rootId));
  qs.set("path", rel);
  return `${origin}/api/library/file?${qs.toString()}`;
}

/** @deprecated use [buildLibraryFileProbeHttpUrl] */
export const buildSmbFileProbeHttpUrl = buildLibraryFileProbeHttpUrl;

export function probeEmbeddedAudioTagsFromHttpUrl(
  httpUrl: string
): EmbeddedAudioTags | null {
  if (!isFfmpegAvailable()) return null;
  try {
    const r = spawnSync(
      "ffprobe",
      [
        "-v",
        "error",
        "-print_format",
        "json",
        "-show_format",
        "-show_streams",
        httpUrl,
      ],
      { encoding: "utf8", timeout: 22_000, maxBuffer: 12 * 1024 * 1024 }
    );
    if (r.status !== 0 || !(r.stdout ?? "").trim()) return null;
    const j = JSON.parse(r.stdout) as unknown;
    return extractEmbeddedTagsFromFfprobeRoot(j);
  } catch {
    return null;
  }
}

/**
 * Async ffprobe so the Node event loop can still serve `/api/library/smb/catalog/status`
 * and loopback `GET …/file` while ffprobe reads the stream (music enrich can take many
 * seconds per file).
 */
export function probeEmbeddedAudioTagsFromHttpUrlAsync(
  httpUrl: string
): Promise<EmbeddedAudioTags | null> {
  if (!isFfmpegAvailable()) return Promise.resolve(null);
  return new Promise((resolve) => {
    const child = spawn(
      "ffprobe",
      [
        "-v",
        "error",
        "-print_format",
        "json",
        "-show_format",
        "-show_streams",
        httpUrl,
      ],
      { stdio: ["ignore", "pipe", "pipe"], windowsHide: true }
    );
    let stdout = "";
    let settled = false;
    const finish = (v: EmbeddedAudioTags | null) => {
      if (settled) return;
      settled = true;
      clearTimeout(to);
      resolve(v);
    };
    const maxBuffer = 12 * 1024 * 1024;
    const to = setTimeout(() => {
      child.kill("SIGKILL");
      finish(null);
    }, 22_000);

    child.stdout?.setEncoding("utf8");
    child.stdout?.on("data", (chunk: string) => {
      stdout += chunk;
      if (stdout.length > maxBuffer) {
        child.kill("SIGKILL");
        finish(null);
      }
    });
    child.stderr?.on("data", () => {
      /* drain */
    });
    child.on("error", () => finish(null));
    child.on("close", (code) => {
      clearTimeout(to);
      if (settled) return;
      if (code !== 0 || !stdout.trim()) {
        finish(null);
        return;
      }
      try {
        const j = JSON.parse(stdout) as unknown;
        finish(extractEmbeddedTagsFromFfprobeRoot(j));
      } catch {
        finish(null);
      }
    });
  });
}

/**
 * Probe embedded tags for an SMB file path (respects `SMB_MUSIC_FFPROBE_TAGS=0`).
 * Prefer [tryProbeEmbeddedAudioTagsAsync] on server request paths so catalog status HTTP
 * is not starved; this sync variant remains for scripts/tests.
 */
export function tryProbeEmbeddedAudioTags(
  rootId: number,
  rel: string
): EmbeddedAudioTags | null {
  const disabled = (process.env.SMB_MUSIC_FFPROBE_TAGS ?? "").trim() === "0";
  if (disabled) return null;
  const url = buildLibraryFileProbeHttpUrl(rootId, rel);
  if (!url) return null;
  return probeEmbeddedAudioTagsFromHttpUrl(url);
}

export async function tryProbeEmbeddedAudioTagsAsync(
  rootId: number,
  rel: string
): Promise<EmbeddedAudioTags | null> {
  const disabled = (process.env.SMB_MUSIC_FFPROBE_TAGS ?? "").trim() === "0";
  if (disabled) return null;
  const url = buildLibraryFileProbeHttpUrl(rootId, rel);
  if (!url) return null;
  return probeEmbeddedAudioTagsFromHttpUrlAsync(url);
}

export type MergedMusicResolution = {
  merged: MusicBrainzTrackResolve;
  /** `tags` | `musicbrainz` | `tags+musicbrainz` | `local` */
  source: string;
  genre: string | null;
};

/**
 * **Tags first** for identity fields; MusicBrainz fills gaps and supplies poster / MBIDs
 * when matched.
 */
export function mergeMusicBrainzWithEmbeddedTags(
  mb: MusicBrainzTrackResolve,
  embedded: EmbeddedAudioTags | null,
  titleFallback: string,
  /** Filename / stem-derived track index — after embedded tags, before MusicBrainz. */
  stemTrackNumber?: number | null
): MergedMusicResolution {
  const e = embedded ?? {};
  const embUsable = embeddedTagsLookUsable(e);

  const title =
    (e.title?.trim() && e.title.trim()) ||
    (mb.title?.trim() && mb.title.trim()) ||
    titleFallback;
  const artist =
    (e.artist?.trim() && e.artist.trim()) ||
    (e.albumArtist?.trim() && e.albumArtist.trim()) ||
    (mb.artist?.trim() && mb.artist.trim()) ||
    mb.artist;
  const album =
    (e.album?.trim() && e.album.trim()) ||
    (mb.album?.trim() && mb.album.trim()) ||
    mb.album;

  const stemTn =
    stemTrackNumber != null &&
    Number.isFinite(stemTrackNumber) &&
    stemTrackNumber > 0
      ? Math.floor(stemTrackNumber)
      : undefined;
  const trackNumber =
    (e.trackNumber != null && Number.isFinite(e.trackNumber) && e.trackNumber > 0
      ? Math.floor(e.trackNumber)
      : undefined) ??
    stemTn ??
    (mb.trackNumber != null && Number.isFinite(mb.trackNumber) && mb.trackNumber > 0
      ? Math.floor(mb.trackNumber)
      : undefined);

  const posterUrl = mb.posterUrl ?? null;
  const recordingMbid = mb.recordingMbid;
  const artistMbid = mb.artistMbid?.trim() ? mb.artistMbid.trim() : undefined;
  const releaseMbid = mb.releaseMbid;
  const releaseDate = mb.unmatched ? undefined : mb.releaseDate;
  const unmatched = mb.unmatched && !embUsable;

  let source: string;
  if (!mb.unmatched && embUsable) source = "tags+musicbrainz";
  else if (!mb.unmatched) source = "musicbrainz";
  else if (embUsable) source = "tags";
  else source = "local";

  return {
    merged: {
      title,
      artist,
      album,
      posterUrl,
      ...(trackNumber != null ? { trackNumber } : {}),
      recordingMbid,
      artistMbid,
      releaseMbid,
      releaseDate,
      unmatched,
    },
    source,
    genre: e.genre?.trim() || null,
  };
}

/** ffprobe tags (when enabled) + merge with an existing MusicBrainz resolution. */
export async function resolveMusicWithFfprobeTags(
  rootId: number,
  rel: string,
  mb: MusicBrainzTrackResolve,
  stemForMb: string
): Promise<MergedMusicResolution> {
  const embedded = await tryProbeEmbeddedAudioTagsAsync(rootId, rel);
  const fb =
    stemForMb.replace(/[._]+/g, " ").trim() ||
    stemForMb ||
    path.basename(rel.replace(/\\/g, "/"));
  return mergeMusicBrainzWithEmbeddedTags(mb, embedded, fb);
}
