import type { Context } from "hono";
import type { LibraryRootEntry } from "./library-config.js";
import {
  readCatalogPayloadFromDisk,
  type CatalogItem,
} from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import { libraryFileRefToDirectPlayUrl } from "./library-direct-play-url.js";

function episodeSortKey(it: CatalogItem): number {
  const e = it.episodeNumber;
  if (typeof e === "number" && Number.isFinite(e)) return Math.floor(e);
  return 9999;
}

function rootEntryFor(
  roots: LibraryRootEntry[],
  rootId: number
): LibraryRootEntry | undefined {
  return roots.find((r) => r.id === rootId);
}

function httpLibraryFileUrl(c: Context, it: CatalogItem): string {
  const u = new URL(c.req.url);
  const origin = `${u.protocol}//${u.host}`;
  const qs = new URLSearchParams();
  qs.set("root", String(it.root));
  qs.set("path", normalizeLibraryCatalogRelPath(it.path));
  return `${origin}/api/library/file?${qs.toString()}`;
}

/**
 * `smb://` MRL for VLC/mpv direct NAS playback (same shape as detail `directPlayUrl`).
 * Falls back to proxied HTTP only if the catalog root id is unknown.
 */
function fileMrlForPlaylistItem(
  c: Context,
  roots: LibraryRootEntry[],
  it: CatalogItem
): string {
  const entry = rootEntryFor(roots, it.root);
  if (!entry) return httpLibraryFileUrl(c, it);
  try {
    const rel = normalizeLibraryCatalogRelPath(it.path);
    const target = libraryPathToTargetEntry(entry, rel);
    return libraryFileRefToDirectPlayUrl(target);
  } catch {
    return httpLibraryFileUrl(c, it);
  }
}

/**
 * M3U playlist of **smb://** locations for one TMDB TV season (ordered by episode number).
 */
export async function buildTvSeasonPlaylistM3u(
  c: Context,
  params: { tmdbId: number; season: number; root?: number },
  roots: LibraryRootEntry[]
): Promise<string> {
  const snap = await readCatalogPayloadFromDisk();
  const lines: string[] = ["#EXTM3U"];
  if (!snap?.items?.length) {
    lines.push("#EXTINF:-1,No catalog loaded");
    lines.push("");
    return lines.join("\n");
  }

  const wantTmdb = Math.floor(params.tmdbId);
  const wantSn = Math.floor(params.season);
  const rootRaw =
    params.root != null && Number.isFinite(params.root)
      ? Math.floor(params.root)
      : null;
  const rootF = rootRaw != null && rootRaw > 0 ? rootRaw : null;

  const eps = snap.items.filter((it) => {
    if (it.category !== "tv") return false;
    if (rootF != null && it.root !== rootF) return false;
    const tid = it.tmdbId;
    if (typeof tid !== "number" || !Number.isFinite(tid) || Math.floor(tid) !== wantTmdb) {
      return false;
    }
    const sn = it.seasonNumber;
    const sNum =
      typeof sn === "number" && Number.isFinite(sn) ? Math.floor(sn) : NaN;
    return sNum === wantSn;
  });
  eps.sort((a, b) => {
    const d = episodeSortKey(a) - episodeSortKey(b);
    if (d !== 0) return d;
    return a.path.localeCompare(b.path, undefined, { sensitivity: "base" });
  });

  for (const it of eps) {
    const epn = it.episodeNumber;
    const epLab =
      typeof epn === "number" && Number.isFinite(epn)
        ? `S${wantSn.toString().padStart(2, "0")}E${Math.floor(epn).toString().padStart(2, "0")}`
        : `S${wantSn}`;
    const titleRaw =
      (it.episodeTitle && String(it.episodeTitle).trim()) ||
      (it.title && String(it.title).trim()) ||
      it.fileName ||
      epLab;
    const title = `${epLab} — ${titleRaw}`.replace(/\r|\n/g, " ").trim();
    lines.push(`#EXTINF:-1,${title}`);
    lines.push(fileMrlForPlaylistItem(c, roots, it));
  }

  if (eps.length === 0) {
    lines.push("#EXTINF:-1,No episodes for this season in the catalog");
    lines.push("");
  }

  return `${lines.join("\n")}\n`;
}
