import { spawn, spawnSync } from "node:child_process";
import { accessSync, constants } from "node:fs";
import type { Readable as NodeReadable } from "node:stream";
import { Readable } from "node:stream";

let ffmpegChecked: boolean | null = null;

export function isFfmpegAvailable(): boolean {
  if (ffmpegChecked !== null) return ffmpegChecked;
  const paths = ["/usr/bin/ffmpeg", "/bin/ffmpeg"];
  for (const p of paths) {
    try {
      accessSync(p, constants.X_OK);
      ffmpegChecked = true;
      return true;
    } catch {
      /* continue */
    }
  }
  const r = spawnSync("ffmpeg", ["-version"], {
    stdio: "ignore",
    encoding: "utf8",
  });
  ffmpegChecked = r.status === 0;
  return ffmpegChecked;
}

export type RemuxStreamOptions = {
  /** Absolute stream index in the container (ffprobe `index`). */
  videoIndex?: number;
  audioIndex?: number;
  /** Embedded text subtitle stream index; muxed as mov_text when set. */
  subtitleIndex?: number | null;
  /** Seek in seconds before opening input (keyframe-accurate with stream copy). */
  startSec?: number;
  /**
   * Cap output height (e.g. 720 for cellular). Forces H.264 re-encode with scale.
   */
  maxHeight?: number;
  /** Audio bitrate kbps when re-encoding (default 192; lower with data-saver). */
  audioBitrateK?: number;
  /**
   * Use `-map 0:v:0 -map 0:a:0` so the first **video** and **audio** streams are used.
   * Required for Matroska where stream `0` can be a cover image / attachment, not H.264.
   */
  mapFirstVideoAndAudioByType?: boolean;
  /** Omit chapters in the output (helps some anime MKVs with ordered editions / segment jumps). */
  stripInputChapters?: boolean;
};

/**
 * Live remux input. Prefer path/storage over HTTP loopback — feeding ffmpeg via
 * `GET /api/library/file` on the same Node process saturates the event loop
 * (hitching + `/api/health` timeouts under load).
 */
export type RemuxByteInput =
  | { kind: "path"; path: string }
  | { kind: "http"; url: string }
  | { kind: "storage"; readFull: () => Promise<NodeReadable> };

/** MPEG-2 / DVD-style sources rarely mux as h264 copy into fMP4 for browsers. */
function needsLegacyBrowserVideoEncode(hintUrl: string): boolean {
  const u = hintUrl.toLowerCase();
  return (
    /\.vob(\?|#|$)/.test(u) ||
    /\.mpeg(\?|#|$)/.test(u) ||
    /\.mpg(\?|#|$)/.test(u) ||
    /\.m2v(\?|#|$)/.test(u) ||
    /\/video_ts\//.test(u) ||
    /\.evo(\?|#|$)/.test(u)
  );
}

/** Basename-only check (SMB logical filename, no full URL). */
export function needsLegacyVideoEncodeByFileName(fileName: string): boolean {
  const u = fileName.toLowerCase();
  return (
    u.endsWith(".vob") ||
    u.endsWith(".mpeg") ||
    u.endsWith(".mpg") ||
    u.endsWith(".m2v") ||
    u.includes("video_ts") ||
    u.endsWith(".evo")
  );
}

/** First video stream codec from a remote file (HTTP URL ffmpeg can read). */
export function ffprobeHttpVideoCodec(httpUrl: string): string | null {
  if (!isFfmpegAvailable()) return null;
  try {
    const r = spawnSync(
      "ffprobe",
      [
        "-v",
        "error",
        "-select_streams",
        "v:0",
        "-show_entries",
        "stream=codec_name",
        "-of",
        "default=nw=1:nk=1",
        httpUrl,
      ],
      { encoding: "utf8", timeout: 25_000, maxBuffer: 64 * 1024 }
    );
    if (r.status !== 0) return null;
    const s = (r.stdout ?? "").trim().toLowerCase();
    return s.length > 0 ? s : null;
  } catch {
    return null;
  }
}

/** Container duration in seconds (remote file URL readable by ffmpeg). */
export function ffprobeHttpDurationSeconds(httpUrl: string): number | null {
  if (!isFfmpegAvailable()) return null;
  try {
    const r = spawnSync(
      "ffprobe",
      [
        "-v",
        "error",
        "-show_entries",
        "format=duration",
        "-of",
        "default=nw=1:nk=1",
        httpUrl,
      ],
      { encoding: "utf8", timeout: 22_000, maxBuffer: 64 * 1024 }
    );
    if (r.status !== 0) return null;
    const s = (r.stdout ?? "").trim();
    const n = Number(s);
    if (!Number.isFinite(n) || n <= 0) return null;
    return n;
  } catch {
    return null;
  }
}

/** Async duration probe (avoids blocking the Node event loop). */
export async function ffprobeHttpDurationSecondsAsync(
  httpUrl: string
): Promise<number | null> {
  if (!isFfmpegAvailable()) return null;
  return await new Promise<number | null>((resolve) => {
    try {
      const child = spawn(
        "ffprobe",
        [
          "-v",
          "error",
          "-show_entries",
          "format=duration",
          "-of",
          "default=nw=1:nk=1",
          httpUrl,
        ],
        { stdio: ["ignore", "pipe", "ignore"] }
      );
      let out = "";
      const killTimer = setTimeout(() => {
        try {
          child.kill("SIGKILL");
        } catch {
          /* ignore */
        }
        resolve(null);
      }, 22_000);
      child.stdout?.setEncoding("utf8");
      child.stdout?.on("data", (chunk) => {
        out += String(chunk);
        if (out.length > 64 * 1024) {
          out = out.slice(-64 * 1024);
        }
      });
      child.on("error", () => {
        clearTimeout(killTimer);
        resolve(null);
      });
      child.on("close", (code) => {
        clearTimeout(killTimer);
        if (code !== 0) return resolve(null);
        const s = out.trim();
        const n = Number(s);
        if (!Number.isFinite(n) || n <= 0) return resolve(null);
        resolve(n);
      });
    } catch {
      resolve(null);
    }
  });
}

/** Codecs that should not be stream-copied into fMP4 for remux playback (e.g. DVD MPEG-2 in MKV). */
export function codecNeedsFmp4VideoTranscode(codec: string): boolean {
  return (
    codec === "mpeg2video" ||
    codec.includes("mpeg2") ||
    codec === "mpeg1video" ||
    codec === "msmpeg4v2" ||
    codec === "msmpeg4v3"
  );
}

function inputFormatFromFileName(fileName: string): string | undefined {
  const ext = fileName.toLowerCase().split(".").pop() ?? "";
  if (ext === "mkv") return "matroska";
  if (ext === "webm") return "webm";
  if (ext === "avi") return "avi";
  if (ext === "ts" || ext === "m2ts" || ext === "mts") return "mpegts";
  return undefined;
}

function remuxToFmp4Stream(
  input: RemuxByteInput,
  logicalFileName: string,
  legacyVideoEncode: boolean,
  abortSignal: AbortSignal,
  streamOpts?: RemuxStreamOptions
): ReadableStream<Uint8Array> {
  const si = streamOpts?.subtitleIndex;
  const mapByType = streamOpts?.mapFirstVideoAndAudioByType === true;
  const vi = streamOpts?.videoIndex ?? 0;
  const ai = streamOpts?.audioIndex ?? 0;
  const start =
    streamOpts?.startSec != null &&
    Number.isFinite(streamOpts.startSec) &&
    streamOpts.startSec > 0.05
      ? streamOpts.startSec
      : 0;

  const args: string[] = [
    "-hide_banner",
    "-loglevel",
    "error",
    "-nostdin",
    "-analyzeduration",
    "15000000",
    "-probesize",
    "15000000",
    "-fflags",
    "+genpts+discardcorrupt",
  ];

  // Seekable inputs: coarse `-ss` *before* `-i` for speed, then a short accurate
  // `-ss` *after* `-i`. Input-only seek + `-c:v copy` lands audio on the exact
  // timestamp while video waits for the next keyframe → audio leads ~1–2s.
  // Pipes are not seekable — never put `-ss` before `pipe:0`.
  const seekable = input.kind === "path" || input.kind === "http";
  let fineSeekSec = 0;
  if (start > 0 && seekable) {
    if (start > 5) {
      args.push("-ss", String(start - 3));
      fineSeekSec = 3;
    } else {
      fineSeekSec = start;
    }
  }

  if (input.kind === "storage") {
    const fmt = inputFormatFromFileName(logicalFileName);
    if (fmt) args.push("-f", fmt);
    args.push("-i", "pipe:0");
  } else if (input.kind === "path") {
    args.push("-i", input.path);
  } else {
    args.push(
      "-user_agent",
      "Mozilla/5.0 (compatible; HomeCinema/1.0; +https://github.com/)"
    );
    args.push("-i", input.url);
  }

  if (start > 0) {
    // Accurate trim for A/V sync (required when video is stream-copied).
    args.push("-ss", String(seekable ? fineSeekSec : start));
  }

  if (mapByType) {
    args.push("-map", "0:v:0", "-map", "0:a:0");
  } else {
    args.push("-map", `0:${vi}`, "-map", `0:${ai}`);
  }

  if (si != null && Number.isFinite(si)) {
    args.push("-map", `0:${si}`, "-c:s", "mov_text");
  }

  if (streamOpts?.stripInputChapters === true) {
    args.push("-map_chapters", "-1");
  }

  const maxHeight =
    streamOpts?.maxHeight != null &&
    Number.isFinite(streamOpts.maxHeight) &&
    streamOpts.maxHeight >= 240
      ? Math.round(streamOpts.maxHeight)
      : 0;
  const forceEncode = legacyVideoEncode || maxHeight > 0;
  const audioBr =
    streamOpts?.audioBitrateK != null &&
    Number.isFinite(streamOpts.audioBitrateK) &&
    streamOpts.audioBitrateK >= 64
      ? Math.round(streamOpts.audioBitrateK)
      : maxHeight > 0 && maxHeight <= 720
        ? 128
        : 192;

  if (forceEncode) {
    if (maxHeight > 0) {
      args.push("-vf", `scale=-2:'min(${maxHeight},ih)'`);
    }
    args.push(
      "-c:v",
      "libx264",
      "-preset",
      "veryfast",
      "-crf",
      maxHeight > 0 && maxHeight <= 720 ? "23" : "21",
      "-pix_fmt",
      "yuv420p",
      "-profile:v",
      "high",
      "-level",
      "4.1"
    );
  } else {
    args.push("-c:v", "copy");
  }

  args.push(
    "-af",
    "aresample=async=1:first_pts=0",
    "-ac",
    "2",
    "-c:a",
    "aac",
    "-b:a",
    `${audioBr}k`,
    "-profile:a",
    "aac_low",
    "-max_muxing_queue_size",
    "2048",
    "-movflags",
    "frag_keyframe+empty_moov+default_base_moof",
    "-f",
    "mp4",
    "pipe:1"
  );

  const stdio: ["pipe" | "ignore", "pipe", "pipe"] =
    input.kind === "storage"
      ? ["pipe", "pipe", "pipe"]
      : ["ignore", "pipe", "pipe"];
  const ff = spawn("ffmpeg", args, { stdio });

  const onAbort = () => {
    ff.kill("SIGKILL");
  };
  abortSignal.addEventListener("abort", onAbort, { once: true });

  ff.stderr?.on("data", (chunk: Buffer) => {
    const line = chunk.toString().trim();
    if (line) console.error("[ffmpeg]", line);
  });

  ff.on("close", () => {
    abortSignal.removeEventListener("abort", onAbort);
  });

  if (input.kind === "storage" && ff.stdin) {
    const stdin = ff.stdin;
    stdin.on("error", (pipeErr: NodeJS.ErrnoException) => {
      if (pipeErr.code === "EPIPE" || pipeErr.code === "ECONNRESET") return;
      console.error("[ffmpeg] stdin", pipeErr);
    });
    void (async () => {
      try {
        const rs = await input.readFull();
        rs.on("error", (err) => {
          console.error("[ffmpeg] storage read", err);
          try {
            ff.kill("SIGKILL");
          } catch {
            /* ignore */
          }
        });
        ff.once("close", () => {
          if (!rs.destroyed) rs.destroy();
        });
        rs.pipe(stdin);
      } catch (e) {
        console.error("[ffmpeg] storage open", e);
        try {
          ff.kill("SIGKILL");
        } catch {
          /* ignore */
        }
      }
    })();
  }

  const stdout = ff.stdout;
  if (!stdout) {
    ff.kill("SIGKILL");
    throw new Error("ffmpeg: no stdout");
  }

  ff.on("error", (err) => {
    console.error("[ffmpeg] spawn error", err);
  });

  return Readable.toWeb(stdout) as ReadableStream<Uint8Array>;
}

/**
 * Remux library bytes (local path or SSH storage pipe) to fragmented MP4 for browsers.
 * Prefer this over HTTP loopback so remux does not re-enter the same Node server.
 */
export function remuxLibraryInputToFmp4(
  input: RemuxByteInput,
  logicalFileName: string,
  abortSignal: AbortSignal,
  streamOpts?: RemuxStreamOptions
): ReadableStream<Uint8Array> {
  const legacy =
    needsLegacyBrowserVideoEncode(`https://x/${logicalFileName}`) ||
    needsLegacyVideoEncodeByFileName(logicalFileName);

  return remuxToFmp4Stream(input, logicalFileName, legacy, abortSignal, {
    ...streamOpts,
    mapFirstVideoAndAudioByType: true,
    stripInputChapters: streamOpts?.stripInputChapters ?? true,
  });
}

/**
 * Remux arbitrary HTTP(S) input to fragmented MP4.
 *
 * Do **not** sync-ffprobe here. Prefer {@link remuxLibraryInputToFmp4} for library
 * files so playback does not HTTP-loopback into this process.
 */
export function remuxHttpUrlToFmp4(
  httpSourceUrl: string,
  logicalFileName: string,
  abortSignal: AbortSignal,
  streamOpts?: RemuxStreamOptions,
  _options?: { probeMpeg2InMkv?: boolean }
): ReadableStream<Uint8Array> {
  return remuxLibraryInputToFmp4(
    { kind: "http", url: httpSourceUrl },
    logicalFileName,
    abortSignal,
    streamOpts
  );
}

export function guessVideoContentType(partKey: string): string | undefined {
  const lower = partKey.toLowerCase();
  const base = lower.split("/").pop() ?? lower;
  if (base.endsWith(".mp4") || base.endsWith(".m4v")) return "video/mp4";
  if (base.endsWith(".webm")) return "video/webm";
  if (base.endsWith(".mkv")) return "video/x-matroska";
  if (base.endsWith(".avi")) return "video/x-msvideo";
  if (base.endsWith(".mpeg") || base.endsWith(".mpg")) return "video/mpeg";
  if (base.endsWith(".ts") || base.endsWith(".m2ts") || base.endsWith(".mts")) {
    return "video/mp2t";
  }
  if (base.endsWith(".vob")) return "video/dvd";
  if (base.endsWith(".flac")) return "audio/flac";
  if (base.endsWith(".mp3")) return "audio/mpeg";
  if (base.endsWith(".m4a") || base.endsWith(".alac")) return "audio/mp4";
  if (base.endsWith(".ogg") || base.endsWith(".oga")) return "audio/ogg";
  if (base.endsWith(".opus")) return "audio/opus";
  if (base.endsWith(".wav")) return "audio/wav";
  if (base.endsWith(".aac")) return "audio/aac";
  return undefined;
}

/** Containers browsers usually cannot play natively in `<video>`. */
export function needsBrowserRemux(partKey: string): boolean {
  const lower = partKey.toLowerCase();
  const ext = lower.split(".").pop() ?? "";
  return (
    ext === "mkv" ||
    ext === "avi" ||
    ext === "wmv" ||
    ext === "mpeg" ||
    ext === "mpg" ||
    ext === "m2ts" ||
    ext === "mts" ||
    ext === "vob" ||
    ext === "ts" ||
    ext === "m2v" ||
    ext === "evo"
  );
}
