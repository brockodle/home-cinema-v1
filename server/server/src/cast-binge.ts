import path from "node:path";

import type { CastQueueEntry } from "./cast-session.js";

/** Filename heuristic for next TV episode (S01E01 → S01E02). */
export function guessNextEpisodeRelativePath(rel: string): string | null {
  const norm = rel.replace(/\\/g, "/");
  const base = path.basename(norm);
  const dir = path.dirname(norm);
  const m =
    /^(.*?)s(\d{1,2})e(\d{1,2})(.*)$/i.exec(base) ??
    /^(.*?)[._-]?(\d{1,2})x(\d{1,2})(.*)$/i.exec(base);
  if (!m) return null;
  const prefix = m[1] ?? "";
  const season = Number(m[2]);
  const episode = Number(m[3]);
  const suffix = m[4] ?? path.extname(base);
  if (!Number.isFinite(season) || !Number.isFinite(episode)) return null;
  const nextEp = episode + 1;
  const epPad = String(nextEp).padStart(2, "0");
  const seaPad = String(season).padStart(2, "0");
  const ext = suffix.includes(".") ? "" : path.extname(base);
  const nextBase = `${prefix}S${seaPad}E${epPad}${ext || suffix}`;
  return dir === "." ? nextBase : `${dir}/${nextBase}`;
}

/** Build up to [limit] binge queue entries from path heuristics. */
export function buildCastBingeQueueFromPath(opts: {
  root: number;
  relativePath: string;
  title?: string;
  limit?: number;
}): CastQueueEntry[] {
  const limit = opts.limit ?? 3;
  const out: CastQueueEntry[] = [];
  let cur = opts.relativePath.replace(/\\/g, "/");
  for (let i = 0; i < limit; i++) {
    const next = guessNextEpisodeRelativePath(cur);
    if (!next || next === cur) break;
    out.push({
      root: opts.root,
      path: next,
      title: opts.title,
      subtitle: path.basename(next),
    });
    cur = next;
  }
  return out;
}
