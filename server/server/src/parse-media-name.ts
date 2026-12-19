/** Heuristics for TMDB search from filenames / folder names. */

export type ParsedVideoHint =
  | {
      kind: "movie";
      title: string;
      year?: number;
      /** Used for TMDB query cleanup: paren/bracket years stay verbatim; loose files get fuzzy strip. */
      movieTitleSource?: "parens" | "brackets" | "separated";
    }
  | {
      kind: "tv";
      title: string;
      season?: number;
      episode?: number;
      /** Filename-derived episode label (leading track index stripped). */
      episodeTitle?: string;
    }
  | { kind: "unknown"; title: string };

/**
 * Strip `[new]`, `[x265]`, etc. — but not a trailing `[(19|20)xx]` year segment
 * (so `Movie [1998]` still matches `YEAR_IN_BRACKETS`).
 */
function stripTrailingNonYearSquareTags(name: string): string {
  let s = name.trim();
  const notYearBracket = /\s*\[(?!(?:19|20)\d{2}\])[^\]]*]\s*$/g;
  for (let i = 0; i < 24; i++) {
    const next = s.replace(notYearBracket, "").trim();
    if (next === s) break;
    s = next;
  }
  return s;
}

const YEAR_IN_PARENS = /^(.+?)\s*\((\d{4})\)\s*$/;
const YEAR_IN_BRACKETS = /^(.+?)\s*\[(\d{4})\]\s*$/;
/** Loose year at end for unknown titles, e.g. `Film 1992` or trailing `(1992)`. */
const YEAR_LOOSE_TAIL = /[.\s_-]*(?:\(|\[)?((?:19|20)\d{2})(?:\)|\])?\s*$/;
/** e.g. `Film.Name.2020` or `Film.Name.2020.1080p` (after TV patterns ruled out). */
const YEAR_SEPARATED = /^(.+?)[._\s-]+((?:19|20)\d{2})(?:[._\s-]+|$)/;
/** `S01E03`, `s01e03`, `S01_E03`, `S01-E03` (episode filenames without show name in the file). */
const TV_SXE =
  /(?:^|[.\s_-])[sS](\d{1,2})[\s._-]*[eE](\d{1,3})(?:[.\s_-]|$)/;
const TV_SEASON_EP = /season\s*(\d+).*episode\s*(\d+)/i;

export function parseMovieFolderOrFileName(baseName: string): ParsedVideoHint {
  const name = stripTrailingNonYearSquareTags(
    baseName.replace(/\.[^.]+$/, "").trim()
  );
  const m = YEAR_IN_PARENS.exec(name);
  if (m) {
    const title = m[1]!.replace(/[._]+/g, " ").trim();
    const year = Number(m[2]);
    return {
      kind: "movie",
      title,
      year: Number.isFinite(year) ? year : undefined,
      movieTitleSource: "parens",
    };
  }
  const mb = YEAR_IN_BRACKETS.exec(name);
  if (mb) {
    const title = mb[1]!.replace(/[._]+/g, " ").trim();
    const year = Number(mb[2]);
    return {
      kind: "movie",
      title,
      year: Number.isFinite(year) ? year : undefined,
      movieTitleSource: "brackets",
    };
  }
  const tv = TV_SXE.exec(name);
  if (tv) {
    const season = Number(tv[1]);
    const episode = Number(tv[2]);
    const before = name.slice(0, tv.index).replace(/[._]+/g, " ").trim();
    const title = before.replace(/[.\s_-]+$/g, "").trim() || name;
    return {
      kind: "tv",
      title,
      season: Number.isFinite(season) ? season : undefined,
      episode: Number.isFinite(episode) ? episode : undefined,
    };
  }
  const se = TV_SEASON_EP.exec(name);
  if (se) {
    const title = name.replace(TV_SEASON_EP, "").replace(/[._]+/g, " ").trim();
    return {
      kind: "tv",
      title: title || name,
      season: Number(se[1]),
      episode: Number(se[2]),
    };
  }
  const ym = YEAR_SEPARATED.exec(name);
  if (ym) {
    const title = ym[1]!.replace(/[._]+/g, " ").trim();
    const year = Number(ym[2]);
    if (title.length >= 1 && Number.isFinite(year) && year >= 1900 && year <= 2100) {
      return {
        kind: "movie",
        title: title || name,
        year,
        movieTitleSource: "separated",
      };
    }
  }
  const cleaned = name.replace(/[._]+/g, " ").trim();
  return { kind: "unknown", title: cleaned || name };
}

/** `(1964)` / `[1998]` anywhere in a show or movie title. */
const YEAR_IN_PARENS_OR_BRACKETS = /\((\d{4})\)|\[(\d{4})\]/;

/** Pull a 19xx/20xx year from a messy title for TMDB/TVDB disambiguation. */
export function extractLooseYearFromTitle(title: string): number | undefined {
  const t = title.replace(/\s+/g, " ").trim();
  const pm = YEAR_IN_PARENS_OR_BRACKETS.exec(t);
  if (pm) {
    const y = Number(pm[1] ?? pm[2]);
    if (Number.isFinite(y) && y >= 1900 && y <= 2100) return y;
  }
  const m = YEAR_LOOSE_TAIL.exec(t);
  if (!m) return undefined;
  const y = Number(m[1]);
  return Number.isFinite(y) && y >= 1900 && y <= 2100 ? y : undefined;
}

export function stripLooseYearFromTitle(title: string): string {
  let s = title
    .replace(/\s*\((?:19|20)\d{2}\)\s*/g, " ")
    .replace(/\s*\[(?:19|20)\d{2}\]\s*/g, " ")
    .replace(YEAR_LOOSE_TAIL, "")
    .replace(/\s+/g, " ")
    .trim();
  return s || title.trim();
}

/**
 * Query string for TMDB/TVDB **series** search when the library title includes a release year
 * in parentheses (e.g. `Hoppity Hooper (1964)` → `Hoppity Hooper`). The year is passed
 * separately via `preferYear` / TMDB year params — appending it to the query often returns
 * zero hits on TheTVDB.
 */
export function tvShowSearchQueryFromTitle(raw: string): string {
  const t = raw.replace(/\s+/g, " ").trim();
  if (!t) return t;
  return stripLooseYearFromTitle(t).trim() || t;
}

/** Leading index like `03` / `010` (disc/track), not `12 Monkeys`. */
const LEADING_INDEX_STRIP = /^(?:0[1-9]\d?|0\d{2,})[\s._-]+/i;

const TRAILING_RELEASE_TOKENS =
  /[\s._-]+(?:(?:t|p|v)\d+|cd[\s._-]?\d{1,2}|disc[\s._-]?\d{1,2}|pt[\s._-]?\d{1,2}|part[\s._-]?\d{1,2}|(?:1080|720|2160|4320|480|576|1440)p|x264|x265|h\.?264|h\.?265|bluray|web[\s._-]?dl|remux|dvdrip|brrip|hdr|atmos|truehd|dts[\s._-]?hd|eac3|ac3)\b/gi;

/**
 * Clean filename-derived titles for TMDB movie search: drop leading track numbers and
 * trailing rip codes (`t00`, `1080p`, …). Titles from `(2004)` / `[2004]` parses are kept
 * as-is (year is already a separate TMDB param and the title is trusted).
 */
function normalizeMovieSearchTypos(s: string): string {
  return s
    .replace(/\bdalmations\b/gi, "Dalmatians")
    .replace(/\binfiniti\b/gi, "Infinity");
}

export function refineFilmTitleForTmdbSearch(
  raw: string,
  hint: Pick<ParsedVideoHint, "kind"> & {
    movieTitleSource?: "parens" | "brackets" | "separated";
  }
): string {
  let s = normalizeMovieSearchTypos(raw.replace(/\s+/g, " ").trim());
  if (!s) return raw.trim();

  const protectTitle =
    hint.kind === "movie" &&
    (hint.movieTitleSource === "parens" ||
      hint.movieTitleSource === "brackets");

  if (protectTitle) {
    return s;
  }

  s = s.replace(LEADING_INDEX_STRIP, "");
  let prev = "";
  for (let i = 0; i < 12 && s !== prev; i++) {
    prev = s;
    s = s.replace(TRAILING_RELEASE_TOKENS, "");
    s = s.replace(/[\s._-]+t\d+$/i, "");
    s = s.replace(/([a-z])t\d{2,}$/i, "$1");
  }
  // Noise like `Captain Marvel 100` — avoid stripping 1–2 digit titles (`Apollo 13`).
  s = s.replace(/\s+\d{3,}$/, "");
  s = s.replace(/\s+/g, " ").trim();
  return s || raw.trim();
}

/** True when the string is only an SxxEyy / Exxx / 5x02 style label (not a human episode title). */
export function tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(raw: string): boolean {
  const t = raw.replace(/[\s._-]+/g, "").toLowerCase();
  return (
    /^s\d{1,2}e\d{1,4}$/.test(t) ||
    /^e\d{1,4}$/.test(t) ||
    /^\d{1,2}x\d{1,4}$/.test(t)
  );
}

/**
 * True when the string embeds an `SxxEyy` release token (`S01E01 x264`, `Show Name S01E01`, …).
 * Not a human episode title from TMDB/TVDB — reject for catalog + UI headlines.
 */
export function tvEpisodeTitleLooksLikeSeasonEpisodeFilenameHeadline(
  raw: string
): boolean {
  const squashed = raw.replace(/[\s._-]+/g, "").toLowerCase();
  return /s\d{1,2}e\d{1,4}/.test(squashed);
}

/**
 * Strip release/codec tokens from a filename tail (after `SxxEyy`) so we do not treat
 * `…S01E01.720p.x264` as the episode title when TMDB has not filled `episodeTitle` yet.
 */
export function refineTvEpisodeFilenameTitleStem(raw: string): string {
  let s = raw.replace(/\s+/g, " ").trim();
  if (!s) return "";
  s = s.replace(LEADING_INDEX_STRIP, "").trim();
  let prev = "";
  for (let i = 0; i < 12 && s !== prev; i++) {
    prev = s;
    s = s.replace(TRAILING_RELEASE_TOKENS, "");
    s = s.replace(/[\s._-]+t\d+$/i, "");
    s = s.replace(/([a-z])t\d{2,}$/i, "$1");
  }
  s = s.replace(/\s+\d{3,}$/g, "").trim();
  s = s.replace(/\s+/g, " ").trim();
  return s;
}

/**
 * TV episode files: SxxEyy and leading `01`/`010` indices; episode title for display / matching.
 */
export function parseTvEpisodeFileName(baseName: string): {
  episode?: number;
  episodeTitle: string;
} {
  const rawStem = baseName.replace(/\.[^.]+$/, "").trim();
  const name = rawStem.replace(/[._]+/g, " ").replace(/\s+/g, " ").trim();

  const tv = TV_SXE.exec(name);
  if (tv) {
    const episode = Number(tv[2]);
    const idx = tv.index ?? 0;
    const after = name
      .slice(idx + tv[0].length)
      .replace(/^[\s._-]+/, "")
      .trim();
    const before = name
      .slice(0, idx)
      .replace(/[.\s_-]+$/g, "")
      .trim();
    let rawTail = after || before || name;
    rawTail = rawTail.replace(LEADING_INDEX_STRIP, "").trim() || rawTail;
    let epTitle = refineTvEpisodeFilenameTitleStem(rawTail);
    if (epTitle.length < 2 && before.trim()) {
      epTitle = refineTvEpisodeFilenameTitleStem(before);
    }
    if (epTitle.length < 2 && after.trim()) {
      epTitle = refineTvEpisodeFilenameTitleStem(after);
    }
    if (tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(epTitle)) {
      epTitle = "";
    }
    return {
      episode: Number.isFinite(episode) ? episode : undefined,
      episodeTitle: epTitle.length >= 2 ? epTitle : "",
    };
  }

  /** Plex-style `Episode 14.mkv` or `Episode 01 Pilot`. */
  const mEpWord = /^episode\s*(\d{1,4})(?:\s|$|[._-])/i.exec(name);
  if (mEpWord) {
    const episode = Number(mEpWord[1]);
    let epTitle = name.slice(mEpWord.index! + mEpWord[0].length).trim();
    epTitle = refineTvEpisodeFilenameTitleStem(epTitle) || "";
    if (tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(epTitle)) epTitle = "";
    return {
      episode: Number.isFinite(episode) ? episode : undefined,
      episodeTitle: epTitle.length >= 2 ? epTitle : "",
    };
  }

  /** Track-style `01` / `010` or single digit `1`–`9` only (not `10`…`99` titles). */
  const m =
    /^(?:0[1-9]\d?|0\d{2,}|[1-9](?!\d))[\s._-]+(.+)$/i.exec(name);
  if (m) {
    const num =
      /^(0[1-9]\d?|0\d{2,}|[1-9](?!\d))[\s._-]+/i.exec(name);
    const rawEp = num ? num[1]! : "";
    const epNum = rawEp.startsWith("0")
      ? Number(rawEp.replace(/^0+/, "") || rawEp)
      : Number(rawEp);
    let epTitle = refineTvEpisodeFilenameTitleStem(m[1]!.trim()) || "";
    if (tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(epTitle)) epTitle = "";
    return {
      episode: Number.isFinite(epNum) ? epNum : undefined,
      episodeTitle: epTitle.length >= 2 ? epTitle : "",
    };
  }

  let tail = refineTvEpisodeFilenameTitleStem(
    name.replace(LEADING_INDEX_STRIP, "").trim() || rawStem,
  );
  if (tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(tail)) tail = "";
  return {
    episodeTitle: tail.length >= 2 ? tail : "",
  };
}

/** Music filename / stem cleanup before MusicBrainz and for on-screen titles. */
export function refineMusicStemForLookup(stem: string): string {
  let s = stem.replace(/[._]+/g, " ").replace(/\s+/g, " ").trim();
  s = s.replace(/^\d{1,3}\s*[-–—.:)]?\s+/i, "").trim();
  s = s.replace(/\s*\(\d+\)\s*$/g, "").trim();
  s = s.replace(/\s+\d{6,}$/g, "").trim();
  s = s.replace(/\s+\d{5}$/g, "").trim();
  return s || stem.trim();
}

/**
 * Track index from `Artist - Album - 01 Title` or leading `01 - Title` (basename without ext).
 */
export function inferLooseMusicTrackNumberFromStem(stemNoExt: string): number | null {
  const t = stemNoExt.replace(/[._]+/g, " ").replace(/\s+/g, " ").trim();
  if (!t) return null;
  const lead =
    /^\s*(\d{1,3})\s*[-–—.)_:]\s*\S/.exec(t) ?? /^\s*(\d{1,3})\s+\S/.exec(t);
  if (lead) {
    const n = Math.floor(Number(lead[1]));
    return n > 0 && n <= 999 ? n : null;
  }
  const parts = t.split(/\s*[-–—]\s+/).filter((p) => p.length > 0);
  if (parts.length >= 2) {
    const last = parts[parts.length - 1]!.trim();
    const m = /^(\d{1,3})\s+/i.exec(last);
    if (m) {
      const n = Math.floor(Number(m[1]));
      return n > 0 && n <= 999 ? n : null;
    }
  }
  return null;
}

export function videoExtensions(): Set<string> {
  return new Set([
    "mkv",
    "mp4",
    "m4v",
    "avi",
    "mov",
    "wmv",
    "webm",
    "mpg",
    "mpeg",
    "ts",
    "m2ts",
    "divx",
    "ogm",
    "3gp",
  ]);
}

export function isVideoFile(name: string): boolean {
  const ext = name.split(".").pop()?.toLowerCase() ?? "";
  return videoExtensions().has(ext);
}

export function audioExtensions(): Set<string> {
  return new Set([
    "mp3",
    "flac",
    "m4a",
    "aac",
    "opus",
    "ogg",
    "wav",
    "wma",
  ]);
}

export function isAudioFile(name: string): boolean {
  const ext = name.split(".").pop()?.toLowerCase() ?? "";
  return audioExtensions().has(ext);
}
