import type { CastSession } from "./cast-session.js";

/** True when the cast stream starts at resumeSec (HLS/ffmpeg trim or progressive ?startSec=). */
export function castStreamTrimmedToResume(
  session: Pick<CastSession, "remux" | "resumeSec">
): boolean {
  const resume = session.resumeSec ?? 0;
  return session.remux === true && resume > 0.05;
}

/** Map DMR/receiver local time to absolute file position. */
export function castAbsolutePositionSec(
  session: Pick<CastSession, "remux" | "resumeSec">,
  streamLocalSec: number
): number {
  return castStreamTrimmedToResume(session)
    ? streamLocalSec + (session.resumeSec ?? 0)
    : streamLocalSec;
}
