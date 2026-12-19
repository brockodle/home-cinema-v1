import { existsSync, readdirSync, statSync } from "node:fs";
import path from "node:path";

import { castHlsCacheDir } from "./cast-hls.js";
import { castRemuxCacheDir } from "./cast-remux-spool.js";
import {
  castHwAccelEnv,
  castMaxHeight,
  castNvencCq,
  castNvencPreset,
  castStreamMode,
  codecNeedsCastTranscode,
  ffmpegEncodersList,
  ffmpegHasNvenc,
  ffmpegHwaccelsList,
  ffmpegNvencRuntimeWorks,
  resolveCastHwAccel,
} from "./hw-transcode.js";
import { getCastSession } from "./cast-session.js";
import {
  castPlaybackBaseUrl,
  castPlaybackConfigured,
  castReceiverAppId,
} from "./cast-playback.js";
import { castSenderAvailable } from "./cast-launcher.js";
import { isFfmpegAvailable } from "./remux.js";

function cacheDirStats(dir: string): { files: number; bytes: number } {
  try {
    if (!existsSync(dir)) return { files: 0, bytes: 0 };
    let files = 0;
    let bytes = 0;
    for (const name of readdirSync(dir)) {
      const fp = path.join(dir, name);
      try {
        const st = statSync(fp);
        if (st.isFile()) {
          files++;
          bytes += st.size;
        }
      } catch {
        /* skip */
      }
    }
    return { files, bytes };
  } catch {
    return { files: 0, bytes: 0 };
  }
}

export function buildCastDiag(): Record<string, unknown> {
  const session = getCastSession();
  const remuxDir = castRemuxCacheDir();
  const hlsDir = castHlsCacheDir();
  const encoders = ffmpegEncodersList();
  const hwaccels = ffmpegHwaccelsList();
  return {
    ok: true,
    ffmpegAvailable: isFfmpegAvailable(),
    nvenc: ffmpegHasNvenc(),
    nvencRuntimeWorks: ffmpegNvencRuntimeWorks(),
    hwAccelResolved: resolveCastHwAccel(),
    castHwAccelEnv: castHwAccelEnv(),
    castStreamMode: castStreamMode(),
    castMaxHeight: castMaxHeight(),
    castNvencPreset: castNvencPreset(),
    castNvencCq: castNvencCq(),
    hwaccels: hwaccels
      .split("\n")
      .map((l) => l.trim())
      .filter((l) => l && !l.startsWith("Hardware")),
  nvencEncoders: encoders
      .split("\n")
      .filter((l) => /nvenc/i.test(l))
      .map((l) => l.trim())
      .slice(0, 12),
    castConfigured: castPlaybackConfigured(),
    castSenderAvailable: castSenderAvailable(),
    receiverAppId: castReceiverAppId() || null,
    playbackBaseUrl: castPlaybackBaseUrl(),
    codecPolicy: {
      hevcNeedsTranscode: codecNeedsCastTranscode("hevc"),
      h264NeedsTranscode: codecNeedsCastTranscode("h264"),
      vp9NeedsTranscode: codecNeedsCastTranscode("vp9"),
    },
    cache: {
      remux: cacheDirStats(remuxDir),
      hls: cacheDirStats(hlsDir),
    },
    lastSession: session
      ? {
          sessionId: session.sessionId,
          state: session.state,
          streamMode: session.streamMode,
          transcodeState: session.transcodeState,
          remux: session.remux,
          errorMessage: session.errorMessage,
          playbackUrl: session.playbackUrl,
          hlsUrl: session.hlsUrl,
        }
      : null,
  };
}
