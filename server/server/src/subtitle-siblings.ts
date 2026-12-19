import path from "node:path";
import type { Readable } from "node:stream";
import type { LibraryRootEntry } from "./library-root.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";

async function readableToUtf8(rs: Readable): Promise<string> {
  const chunks: Buffer[] = [];
  for await (const chunk of rs) {
    chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
  }
  return Buffer.concat(chunks).toString("utf8");
}

export type SiblingSubtitle = {
  /** Relative path under the library root. */
  path: string;
  /** Basename only (e.g. `Show.S01E01.en.srt`). */
  name: string;
  language?: string;
};

const SRT_RE = /\.srt$/i;
/** `name.en.srt` / `name.eng.srt` / `name.en.forced.srt` language token. */
const LANG_IN_NAME_RE = /\.([a-z]{2,3})(?:\.[a-z0-9_-]+)?\.srt$/i;

/**
 * Sibling `.srt` names next to a video: `basename.srt`, `basename.*.srt`.
 */
export function siblingSubtitleNamesForVideo(videoBase: string): string[] {
  const stem = videoBase.replace(/\.[^.]+$/i, "");
  if (!stem) return [];
  return [`${stem}.srt`];
}

export function isSiblingSubtitleForVideo(
  videoBase: string,
  candidateName: string
): boolean {
  if (!SRT_RE.test(candidateName)) return false;
  const stem = videoBase.replace(/\.[^.]+$/i, "");
  if (!stem) return false;
  const lower = candidateName.toLowerCase();
  const stemLower = stem.toLowerCase();
  if (lower === `${stemLower}.srt`) return true;
  // basename.en.srt / basename.en.forced.srt / basename.sdh.srt
  return lower.startsWith(`${stemLower}.`) && lower.endsWith(".srt");
}

export function languageHintFromSiblingName(name: string): string | undefined {
  const m = LANG_IN_NAME_RE.exec(name);
  if (!m?.[1]) return undefined;
  return m[1].toLowerCase();
}

/**
 * List sidecar `.srt` files beside [normRel] video under [entry].
 */
export async function listSiblingSubtitles(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  normRel: string
): Promise<SiblingSubtitle[]> {
  const norm = normalizeLibraryCatalogRelPath(normRel);
  const posix = norm.replace(/[/\\]/g, "/");
  const base = path.posix.basename(posix);
  const dir = path.posix.dirname(posix);
  const dirRel = dir === "." ? "" : dir;
  const dirRef = libraryPathToTargetEntry(entry, dirRel);
  let entries;
  try {
    entries = await storage.listDirectory(dirRef);
  } catch {
    return [];
  }
  const out: SiblingSubtitle[] = [];
  for (const ent of entries) {
    if (ent.isDirectory) continue;
    const name = ent.name;
    if (!isSiblingSubtitleForVideo(base, name)) continue;
    const childRel = dirRel ? `${dirRel}/${name}` : name;
    out.push({
      path: normalizeLibraryCatalogRelPath(childRel),
      name,
      language: languageHintFromSiblingName(name),
    });
  }
  out.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: "base" }));
  return out;
}

/** Prefer exact `basename.srt`, then shortest name (usually `basename.en.srt`). */
export function pickPreferredSibling(
  siblings: SiblingSubtitle[],
  videoBase: string
): SiblingSubtitle | null {
  if (siblings.length === 0) return null;
  const stem = videoBase.replace(/\.[^.]+$/i, "");
  const exact = siblings.find(
    (s) => s.name.toLowerCase() === `${stem.toLowerCase()}.srt`
  );
  if (exact) return exact;
  return [...siblings].sort((a, b) => a.name.length - b.name.length)[0] ?? null;
}

export async function readSiblingSubtitleSrt(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  siblingRel: string
): Promise<string> {
  const ref = libraryPathToTargetEntry(entry, siblingRel);
  const rs = await storage.getReadStream(ref);
  const text = await readableToUtf8(rs);
  if (text.trim().length === 0) {
    throw new Error("sibling_subtitle_empty");
  }
  return text;
}
