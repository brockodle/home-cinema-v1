/**
 * Library layout conventions (Synology-style):
 * - `TV Shows/` or `TV Show/` — show → season → episodes.
 * - `Movies/` — direct movie files or `Movies/<Film>/<files>`.
 * - `Music/` often with `Music(C)/`, `Music(FLAC)/`, … — artist → album → tracks.
 */

import {
  isAudioFile,
  isVideoFile,
  refineMusicStemForLookup,
} from "./parse-media-name.js";

function pathSegments(relPath: string): string[] {
  return relPath.replace(/\\/g, "/").split("/").filter(Boolean).map((s) => {
    try {
      return decodeURIComponent(s);
    } catch {
      return s;
    }
  });
}

function normSeg(s: string): string {
  return s.trim().toLowerCase();
}

/** Normalize a single directory name for silo matching (collapse inner whitespace). */
export function normalizeLibraryDirSegment(name: string): string {
  return name.trim().toLowerCase().replace(/\s+/g, " ");
}

/** True if a directory segment names the top-level music library (incl. `Music(C)`, `Music(FLAC)`). */
export function pathSegmentIsMusicSilo(name: string): boolean {
  const s = normalizeLibraryDirSegment(name);
  if (s === "music" || s === "music library") return true;
  if (s.startsWith("music(")) return true;
  return false;
}

/** True if a directory segment names the TV library root (`TV Shows`, `TV Show`, …). */
export function pathSegmentIsTvShowsSilo(name: string): boolean {
  const s = normalizeLibraryDirSegment(name);
  return s === "tv shows" || s === "tv-shows" || s === "tv show";
}

/** True if a directory segment names the movies library root. */
export function pathSegmentIsMovieSilo(name: string): boolean {
  const s = normalizeLibraryDirSegment(name);
  return (
    s === "movies" ||
    s === "movie" ||
    s === "films" ||
    /** Synology / DLNA layouts often use a single `video` library folder. */
    s === "video"
  );
}

/** True if any path segment matches one of the names (case-insensitive). */
export function pathHasFolderSegment(
  relPath: string,
  folderNames: string[]
): boolean {
  const segs = pathSegments(relPath).map(normSeg);
  const want = folderNames.map((n) => normSeg(n));
  return segs.some((s) => want.includes(s));
}

export function pathHasTvShowsFolder(relPath: string): boolean {
  return pathSegments(relPath).some((seg) => pathSegmentIsTvShowsSilo(seg));
}

export function pathHasMoviesFolder(relPath: string): boolean {
  return pathHasFolderSegment(relPath, ["movies", "movie", "films"]);
}

export function pathHasMusicFolder(relPath: string): boolean {
  return pathSegments(relPath).some((seg) => pathSegmentIsMusicSilo(seg));
}

/** `Music Videos/`, `Music Video/`, etc. — dedicated MV library folders (not audio `Music/`). */
export function pathSegmentIsMusicVideoSilo(name: string): boolean {
  const s = normalizeLibraryDirSegment(name);
  return (
    s === "music videos" ||
    s === "music video" ||
    s === "music-videos" ||
    s === "music-video" ||
    s === "musicvideos" ||
    s === "musicvideo"
  );
}

export function pathHasMusicVideosFolder(relPath: string): boolean {
  return pathSegments(relPath).some((seg) => pathSegmentIsMusicVideoSilo(seg));
}

/**
 * True when the Media library root folder (share-relative `basePath`) is or contains a
 * `Music Videos`-style segment, e.g. `smb://nas/usbshare4/Music%20Videos` → `/Music Videos`.
 * Catalog `relPath` is then under that folder, so {@link pathHasMusicVideosFolder} on `relPath`
 * alone would miss music videos on a dedicated MV root.
 */
export function pathHasMusicVideosFolderInLibraryBase(basePath: string): boolean {
  return pathSegments(basePath.replace(/\\/g, "/")).some((seg) =>
    pathSegmentIsMusicVideoSilo(seg)
  );
}

function prettyShowFolderName(s: string): string {
  return s.replace(/[._]+/g, " ").trim();
}

function romanToInt(s: string): number | undefined {
  const map: Record<string, number> = {
    i: 1,
    ii: 2,
    iii: 3,
    iv: 4,
    v: 5,
    vi: 6,
    vii: 7,
    viii: 8,
    ix: 9,
    x: 10,
    xi: 11,
    xii: 12,
  };
  const n = map[s.trim().toLowerCase()];
  return Number.isFinite(n) ? n : undefined;
}

/**
 * Map a folder name to a season index when it looks like `Season 3`, `S03`, UK `Series 5`,
 * `Book Two` (Avatar), `Specials`, `Extras`, etc.
 */
export function parseSeasonFolderName(name: string): number | undefined {
  const t = name.trim();
  const m1 = /^season\s*(\d+)/i.exec(t);
  if (m1) return Number(m1[1]);
  const m2 = /^s(\d{1,2})$/i.exec(t);
  if (m2) return Number(m2[1]);
  /** `S01 Saiyan Saga`, `S01.Title` — season index at start, not whole-folder exact `S01`. */
  const m2prefix = /^s(\d{1,2})(?=[\s._-]|$)/i.exec(t);
  if (m2prefix) return Number(m2prefix[1]);
  if (/^specials?$/i.test(t)) return 0;
  if (/^extras?$/i.test(t)) return 0;

  const seriesNum = /^(?:series|série)\s*(\d{1,2})\b/i.exec(t);
  if (seriesNum) return Number(seriesNum[1]);

  const seriesRoman = /^(?:series|série)\s*([ivx]{1,4})\b/i.exec(t);
  if (seriesRoman) {
    const n = romanToInt(seriesRoman[1]!);
    if (n != null) return n;
  }

  const bookNum = /^book\s*(\d{1,2})\b/i.exec(t);
  if (bookNum) return Number(bookNum[1]);

  const bookRoman = /^book\s*([ivx]{1,4})\b/i.exec(t);
  if (bookRoman) {
    const n = romanToInt(bookRoman[1]!);
    if (n != null) return n;
  }

  return undefined;
}

function isSeasonLikeFolder(name: string): boolean {
  const t = name.trim();
  return (
    parseSeasonFolderName(name) !== undefined ||
    /^season\s*\d+/i.test(t) ||
    /^s\d{1,2}$/i.test(t) ||
    /^(?:series|série)\s*(\d{1,2}|[ivx]{1,4})\b/i.test(t) ||
    /^book\s*(\d{1,2}|[ivx]{1,4})\b/i.test(t)
  );
}

/** True when [name] is a Plex-style season/specials folder under a TV series. */
export function isTvEpisodeFolderName(name: string): boolean {
  return isSeasonLikeFolder(name);
}

/**
 * From `TV Shows/<Show>/<Season n>/file`, or `TV Shows/<Show>/file` when episodes sit directly
 * under the series folder. Without a `TV Shows` segment, uses the last path segments the same way.
 */
export function parseStandardTvShowLayout(relPath: string): {
  showTitle: string | null;
  seasonNumber: number | undefined;
} {
  const segs = pathSegments(relPath);
  if (segs.length < 2) return { showTitle: null, seasonNumber: undefined };

  const tvIdx = segs.findIndex(
    (s) => normSeg(s) === "tv shows" || normSeg(s) === "tv-shows"
  );
  const tail = tvIdx >= 0 ? segs.slice(tvIdx + 1) : segs;

  if (tail.length < 1) return { showTitle: null, seasonNumber: undefined };

  const fileSeg = tail[tail.length - 1]!;
  if (!isVideoFile(fileSeg)) return { showTitle: null, seasonNumber: undefined };

  /**
   * `TV Shows/Episode.mkv` with no series folder — group under one synthetic show so the UI
   * isn’t one “series” per file.
   */
  if (tail.length === 1) {
    if (tvIdx >= 0) {
      return {
        showTitle: "TV Shows (add series subfolders)",
        seasonNumber: undefined,
      };
    }
    return { showTitle: null, seasonNumber: undefined };
  }

  if (tail.length === 2) {
    const showTitle = prettyShowFolderName(tail[0]!);
    return showTitle
      ? { showTitle, seasonNumber: undefined }
      : { showTitle: null, seasonNumber: undefined };
  }

  /**
   * Under `TV Shows/<Series>/…`, Plex always uses the **first** segment as the series name.
   * Deeper folders may be UK `Series N`, `Book N`, saga names, rip group folders, etc.
   * Previously we treated the parent of the file as the show when it wasn’t `Season N`,
   * which turned folders like `11eyes` or arc names into fake series.
   */
  if (tvIdx >= 0 && tail.length >= 3) {
    const showTitle = prettyShowFolderName(tail[0]!);
    if (!showTitle) return { showTitle: null, seasonNumber: undefined };
    let seasonNumber: number | undefined;
    for (let i = tail.length - 2; i >= 1; i--) {
      const seg = tail[i]!;
      if (isSeasonLikeFolder(seg)) {
        seasonNumber = parseSeasonFolderName(seg);
        break;
      }
    }
    return { showTitle, seasonNumber };
  }

  const seasonFolder = tail[tail.length - 2]!;
  const showFolder = tail[tail.length - 3]!;

  if (isSeasonLikeFolder(seasonFolder)) {
    const showTitle = prettyShowFolderName(showFolder);
    if (!showTitle) return { showTitle: null, seasonNumber: undefined };
    return {
      showTitle,
      seasonNumber: parseSeasonFolderName(seasonFolder),
    };
  }

  /** `…/Aqua Teen/file.mkv` or `…/TV/Aqua Teen/file.mkv` — show is the folder that holds the file. */
  if (tail.length >= 3) {
    const showTitle = prettyShowFolderName(showFolder);
    if (showTitle) {
      const sn = parseSeasonFolderName(seasonFolder);
      return {
        showTitle,
        seasonNumber: sn,
      };
    }
  }

  const showTitle = prettyShowFolderName(seasonFolder);
  return showTitle
    ? { showTitle, seasonNumber: undefined }
    : { showTitle: null, seasonNumber: undefined };
}

/** Series folder rel path from a catalog row (`Harmonquest/Season 1/…` → `Harmonquest`). */
export function tvShowFolderRelFromCatalogPath(relPath: string): string | null {
  const norm = relPath.replace(/\\/g, "/").trim();
  if (!norm) return null;
  const segs = pathSegments(norm);
  if (segs.length < 2) return null;

  const tvIdx = segs.findIndex(
    (s) => normSeg(s) === "tv shows" || normSeg(s) === "tv-shows"
  );
  const tail = tvIdx >= 0 ? segs.slice(tvIdx + 1) : segs;
  if (tail.length < 2) return null;

  const fileSeg = tail[tail.length - 1]!;
  if (!isVideoFile(fileSeg)) return null;

  const prefix = tvIdx >= 0 ? segs.slice(0, tvIdx + 1) : [];
  const showSeg = tail[0]!;
  const showRel = [...prefix, showSeg].join("/");
  return showRel.length > 0 ? showRel : null;
}

/** Series folder title from a Plex-style TV path (same rules as [parseStandardTvShowLayout]). */
export function inferTvShowFolderTitleFromRelPath(rel: string): string | null {
  return parseStandardTvShowLayout(rel).showTitle;
}

/**
 * Group TV catalog rows under one show hub. Plex folder name wins over API titles so
 * `Doctor Who (2023)/Specials/…` and `…/Season 1/S01E07.mkv` stay together even when
 * TVDB returns a different series name or a partial match sets [title] to an episode name.
 */
export function catalogTvShowGroupingKey(item: {
  path: string;
  tvShowTitle?: string | null;
  title?: string | null;
  fileName?: string | null;
}): string {
  const layoutShow = parseStandardTvShowLayout(item.path).showTitle?.trim();
  if (layoutShow && layoutShow.length >= 2) return layoutShow;
  const explicit = (item.tvShowTitle ?? "").trim();
  if (explicit) return explicit;
  const fromPath = inferTvShowFolderTitleFromRelPath(item.path)?.trim();
  if (fromPath) return fromPath;
  return (item.title ?? item.fileName ?? "?").trim();
}

/** True when path looks like a TV library root (Plex-style folder names). */
export function pathLikelyTvLibraryRoot(relPath: string): boolean {
  return pathHasTvShowsFolder(relPath) ||
    pathHasFolderSegment(relPath, ["tv", "television", "series"]);
}

/**
 * `Music/<Artist>/<Album>/track` or `…/music/<Artist>/track`. Uses folder names when present.
 */
export function parseStandardMusicLayout(relPath: string): {
  pathArtist: string | null;
  pathAlbum: string | null;
} {
  const segs = pathSegments(relPath);
  if (segs.length < 2) return { pathArtist: null, pathAlbum: null };

  let musicIdx = -1;
  for (let i = 0; i < segs.length; i++) {
    if (pathSegmentIsMusicSilo(segs[i]!)) musicIdx = i;
  }
  const tail = musicIdx >= 0 ? segs.slice(musicIdx + 1) : segs;

  const fileSeg = tail[tail.length - 1]!;
  if (!isAudioFile(fileSeg)) return { pathArtist: null, pathAlbum: null };

  if (tail.length < 2) return { pathArtist: null, pathAlbum: null };

  // Artist is always the first folder directly under the music library silo.
  const pathArtist = prettyShowFolderName(tail[0]!);
  if (!pathArtist) return { pathArtist: null, pathAlbum: null };

  if (tail.length === 2) {
    return { pathArtist, pathAlbum: null };
  }

  const pathAlbum = prettyShowFolderName(tail[1]!);
  return { pathArtist, pathAlbum: pathAlbum || null };
}

/** Strip top-level folder guest credits for artist grid grouping. */
export function musicArtistGroupingKey(folderArtist: string): string {
  const trimmed = folderArtist.trim();
  if (!trimmed) return "Unknown artist";
  const match = trimmed.match(/\s+(?:feat\.?|ft\.?|featuring)\s+/i);
  if (match && match.index != null) {
    const primary = trimmed.slice(0, match.index).trim();
    if (primary) return primary;
  }
  return trimmed;
}

/**
 * When paths are flat (`track.mp3` at share root) or MusicBrainz misses, still bucket tracks:
 * `Artist - Title` filenames, then `libraryLabel / parent folder`, then A–Z by title.
 */
export function inferMusicLibraryMeta(
  relPath: string,
  fileName: string,
  libraryLabel: string
): { pathArtist: string | null; pathAlbum: string | null } {
  const layout = parseStandardMusicLayout(relPath);
  if (layout.pathArtist || layout.pathAlbum) return layout;

  const segs = pathSegments(relPath);
  const stemRaw = fileName.replace(/\.[^.]+$/, "");
  const stemClean = refineMusicStemForLookup(stemRaw);

  const mDash =
    /^\s*(?:\d{1,3}\s*[-–—.:)]?\s*)?(.+?)\s*[-–—]\s*(.+?)\s*$/i.exec(
      stemClean
    );
  if (mDash) {
    const a = mDash[1]!.trim();
    const t = mDash[2]!.trim();
    if (
      a.length >= 2 &&
      a.length <= 120 &&
      t.length >= 1 &&
      !/^\d+$/.test(a)
    ) {
      return { pathArtist: a, pathAlbum: "Singles" };
    }
  }

  const rootLabel = (libraryLabel || "Music library").trim() || "Music library";
  const letter =
    stemClean.length > 0 && /^[a-z0-9]/i.test(stemClean)
      ? stemClean[0]!.toUpperCase()
      : "#";

  if (segs.length < 2) {
    return {
      pathArtist: rootLabel,
      pathAlbum: `Sorted · ${letter}`,
    };
  }

  const parent = prettyShowFolderName(segs[segs.length - 2]!);
  if (parent) {
    return {
      pathArtist: rootLabel,
      pathAlbum: parent,
    };
  }

  return {
    pathArtist: rootLabel,
    pathAlbum: `Sorted · ${letter}`,
  };
}

/** Infer folder artist/album for a catalog row when metadata omitted them. */
export function inferMusicCatalogPathFields(
  relPath: string,
  fileName: string
): { pathArtist: string | null; pathAlbum: string | null } {
  return inferMusicLibraryMeta(relPath, fileName, "");
}

/** Strict `Music/<Artist>/<Album>/track` folder fields — no filename/tag fallbacks. */
export function strictMusicFolderFieldsFromPath(
  relPath: string,
  _fileName = ""
): { pathArtist: string | null; pathAlbum: string | null } {
  return parseStandardMusicLayout(relPath);
}

/** Folder artist/album from library path — authoritative for music library grouping. */
export function musicFolderFieldsFromPath(
  relPath: string,
  fileName: string,
  _libraryLabel = ""
): { pathArtist: string | null; pathAlbum: string | null } {
  return strictMusicFolderFieldsFromPath(relPath, fileName);
}

/** Catalog-relative path prefix through the artist folder (scoped NAS discovery). */
export function musicArtistFolderPrefixFromPath(relPath: string): string | null {
  const segs = pathSegments(relPath);
  if (segs.length < 2) return null;
  const fileSeg = segs[segs.length - 1]!;
  if (!isAudioFile(fileSeg)) return null;

  let musicIdx = -1;
  for (let i = 0; i < segs.length; i++) {
    if (pathSegmentIsMusicSilo(segs[i]!)) musicIdx = i;
  }
  const artistIdx = musicIdx >= 0 ? musicIdx + 1 : 0;
  if (artistIdx >= segs.length - 1) return null;
  return segs.slice(0, artistIdx + 1).join("/");
}

/**
 * When the library root is already `…/Music(FLAC)` but catalog paths still include
 * a leading `Music(FLAC)/` segment, strip segments duplicated by the root base path.
 */
export function stripRedundantRootScopePrefix(
  rootBasePath: string,
  prefix: string
): string {
  const baseSegs = pathSegments(rootBasePath.replace(/\\/g, "/"));
  let preSegs = pathSegments(prefix);
  while (preSegs.length > 1 && baseSegs.length > 0) {
    const tail = normalizeLibraryDirSegment(baseSegs[baseSegs.length - 1]!);
    const head = normalizeLibraryDirSegment(preSegs[0]!);
    if (tail === head) {
      preSegs = preSegs.slice(1);
      baseSegs.pop();
    } else break;
  }
  if (preSegs.length === 0) throw new Error("scope_prefix_empty");
  return preSegs.join("/");
}
