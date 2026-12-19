import { createHash } from "node:crypto";
import type { CatalogItem } from "./library-catalog.js";

/** `<base> - partN` or ` - ptN` before extension. */
export const MULTIPART_FILENAME_SUFFIX =
  /\s-\s(part|pt)\s*(\d+)\s*$/i;

export type CatalogMultipartInfo = {
  groupId: string;
  partIndex: number;
  partCount: number;
  baseTitle: string;
  editionHint?: "extended" | "theatrical" | "unknown";
};

export function parseMultipartFileName(
  fileName: string
): { baseTitle: string; partIndex: number } | null {
  const stem = fileName.replace(/\.[^.]+$/, "").trim();
  const m = MULTIPART_FILENAME_SUFFIX.exec(stem);
  if (!m) return null;
  const partIndex = parseInt(m[2]!, 10);
  const baseTitle = stem.slice(0, m.index).trim();
  if (!baseTitle || !Number.isFinite(partIndex) || partIndex < 1) return null;
  return { baseTitle, partIndex };
}

function normalizeBaseTitle(title: string): string {
  return title.trim().toLowerCase().replace(/\s+/g, " ");
}

export function multipartGroupId(baseTitle: string): string {
  const n = normalizeBaseTitle(baseTitle);
  return createHash("sha256").update(`multipart:${n}`).digest("hex").slice(0, 16);
}

function editionHintFromPath(path: string, fileName: string): CatalogMultipartInfo["editionHint"] {
  const hay = `${path}/${fileName}`.toLowerCase();
  if (/\(ext\.?\)|extended|\bee\b/.test(hay)) return "extended";
  if (/theatrical|\bte\b/.test(hay)) return "theatrical";
  return "unknown";
}

function isMovieLike(it: CatalogItem): boolean {
  const c = `${it.category ?? ""}`.toLowerCase();
  const k = `${it.kind ?? ""}`.toLowerCase();
  return c === "movie" || k === "movie";
}

/**
 * Group movie files whose names end with ` - partN` / ` - ptN` (cross-root capable).
 */
export function applyMultipartFields(items: CatalogItem[]): CatalogItem[] {
  const parsed = new Map<
    string,
    Array<{ item: CatalogItem; partIndex: number; baseTitle: string }>
  >();

  for (const it of items) {
    if (!isMovieLike(it)) continue;
    const p = parseMultipartFileName(it.fileName);
    if (!p) continue;
    const gid = multipartGroupId(p.baseTitle);
    const list = parsed.get(gid) ?? [];
    list.push({ item: it, partIndex: p.partIndex, baseTitle: p.baseTitle });
    parsed.set(gid, list);
  }

  const groupMeta = new Map<
    string,
    { partCount: number; baseTitle: string; editionHint: CatalogMultipartInfo["editionHint"] }
  >();
  for (const [gid, list] of parsed) {
    if (list.length === 0) continue;
    const partCount = Math.max(...list.map((x) => x.partIndex));
    const baseTitle = list[0]!.baseTitle;
    const editionHint =
      list.map((x) =>
        editionHintFromPath(x.item.path, x.item.fileName)
      ).find((e) => e === "extended") ??
      list.map((x) =>
        editionHintFromPath(x.item.path, x.item.fileName)
      ).find((e) => e === "theatrical") ??
      "unknown";
    groupMeta.set(gid, { partCount, baseTitle, editionHint });
  }

  if (groupMeta.size === 0) return items;

  return items.map((it) => {
    if (!isMovieLike(it)) return it;
    const p = parseMultipartFileName(it.fileName);
    if (!p) return it;
    const gid = multipartGroupId(p.baseTitle);
    const meta = groupMeta.get(gid);
    if (!meta) return it;
    const multipart: CatalogMultipartInfo = {
      groupId: gid,
      partIndex: p.partIndex,
      partCount: meta.partCount,
      baseTitle: meta.baseTitle,
      editionHint: meta.editionHint,
    };
    return { ...it, multipart };
  });
}

/** Ordered part rows for stitched playback (same groupId). */
export function multipartPartsForGroup(
  items: CatalogItem[],
  groupId: string
): CatalogItem[] {
  return items
    .filter(
      (it) =>
        isMovieLike(it) &&
        it.multipart != null &&
        it.multipart.groupId === groupId
    )
    .slice()
    .sort(
      (a, b) =>
        (a.multipart!.partIndex ?? 0) - (b.multipart!.partIndex ?? 0) ||
        a.root - b.root ||
        a.path.localeCompare(b.path)
    );
}
