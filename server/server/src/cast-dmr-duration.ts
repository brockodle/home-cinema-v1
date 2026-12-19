import type { CastSession } from "./cast-session.js";

/** Stream-local duration Chromecast DMR should see (trimmed when resuming remux). */
export function dmrMediaDurationSec(
  session: Pick<CastSession, "fileDurationSec" | "resumeSec" | "remux">
): number | undefined {
  const file = session.fileDurationSec;
  if (file == null || file <= 0) return undefined;
  const resume = session.resumeSec ?? 0;
  const trimmed = session.remux && resume > 0.05;
  return trimmed ? Math.max(0.5, file - resume) : file;
}
