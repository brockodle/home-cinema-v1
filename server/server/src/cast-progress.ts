import type { CastSession } from "./cast-session.js";
import { putPlaybackProgress } from "./playback-progress.js";

const COMPLETED_RATIO = 0.92;

export function castProgressCompleted(
  positionSec: number,
  fileDurationSec: number | null | undefined,
  explicit = false
): boolean {
  if (explicit) return true;
  if (fileDurationSec == null || fileDurationSec <= 10) return false;
  return positionSec / fileDurationSec >= COMPLETED_RATIO;
}

export async function persistCastProgress(
  session: CastSession,
  opts: { positionSec: number; completed?: boolean }
): Promise<void> {
  const pos = Math.max(0, opts.positionSec);
  const completed = castProgressCompleted(
    pos,
    session.fileDurationSec,
    opts.completed === true
  );
  await putPlaybackProgress({
    root: session.root,
    path: session.path,
    positionSec: pos,
    durationSec: session.fileDurationSec,
    completed,
  });
}
