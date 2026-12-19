import { getSqliteCatalogStoreSync } from "./catalog-store/index.js";
import {
  readCatalogPayloadFromDisk,
  type CatalogItem,
} from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import {
  getCastSession,
  patchCastSessionFileDuration,
  type CastSession,
} from "./cast-session.js";
import { ffprobeHttpDurationSecondsAsync } from "./remux.js";

function durationFromCatalogItem(item: CatalogItem | null): number | null {
  if (!item) return null;
  const dur = item.durationSec;
  if (dur == null || !Number.isFinite(Number(dur)) || Number(dur) <= 0) {
    return null;
  }
  return Number(dur);
}

/** Sync lookup (sqlite store or warm in-memory catalog cache). */
export function lookupCatalogDurationSecSync(
  root: number,
  rel: string
): number | null {
  const norm = normalizeLibraryCatalogRelPath(rel);
  const store = getSqliteCatalogStoreSync();
  if (store) {
    return durationFromCatalogItem(store.getItem(root, norm));
  }
  return null;
}

export async function lookupCatalogDurationSecAsync(
  root: number,
  rel: string
): Promise<number | null> {
  const sync = lookupCatalogDurationSecSync(root, rel);
  if (sync != null) return sync;
  const payload = await readCatalogPayloadFromDisk();
  if (!payload?.items?.length) return null;
  const norm = normalizeLibraryCatalogRelPath(rel).toLowerCase();
  for (const it of payload.items) {
    if (it.root !== root) continue;
    if (normalizeLibraryCatalogRelPath(it.path).toLowerCase() !== norm) {
      continue;
    }
    return durationFromCatalogItem(it);
  }
  return null;
}

export async function enrichCastSessionBodyWithDuration(
  body: Record<string, unknown>
): Promise<Record<string, unknown>> {
  if (body.durationSec != null) return body;
  const root = Number(body.root ?? 0);
  const rel = String(body.path ?? "").trim();
  if (!rel || !Number.isFinite(root)) return body;
  const dur = await lookupCatalogDurationSecAsync(root, rel);
  if (dur == null) return body;
  return { ...body, durationSec: dur };
}

/** ffprobe fallback when catalog lacks duration (remux casts). */
export async function probeAndPatchCastSessionDuration(
  session: CastSession,
  probeHttpUrl: string
): Promise<void> {
  const cur = getCastSession();
  if (cur?.sessionId !== session.sessionId) return;
  if (cur.fileDurationSec != null && cur.fileDurationSec > 0) return;
  const probed = await ffprobeHttpDurationSecondsAsync(probeHttpUrl);
  if (probed == null || probed <= 0) return;
  patchCastSessionFileDuration(session.sessionId, probed);
}
