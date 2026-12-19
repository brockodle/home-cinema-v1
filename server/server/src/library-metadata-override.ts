import path from "node:path";
import { formatUnknownError } from "./format-unknown-error.js";
import {
  extractLooseYearFromTitle,
  isAudioFile,
  isVideoFile,
  refineFilmTitleForTmdbSearch,
  refineMusicStemForLookup,
  stripLooseYearFromTitle,
  tvShowSearchQueryFromTitle,
  type ParsedVideoHint,
} from "./parse-media-name.js";
import {
  analyzeVideoFilePathForMetadata,
  attachLibraryMetaSchema,
  buildLibraryFileMetadata,
  buildLibraryMovieMetadataTmdbOnly,
  buildLibraryMusicMetadataMusicbrainzOnly,
  buildLibraryMusicVideoMetadataImvdbOnly,
  buildLibraryTvMetadataTvdbOnly,
  finalizeLibraryMetadataCacheWrite,
  parseVideoHintForPath,
  type ParsedVideoPathContext,
} from "./library-metadata-resolve.js";
import type { LibraryStoragePool } from "./library-storage-pool.js";
import type { LibraryRootEntry } from "./library-config.js";
import { parseStandardTvShowLayout } from "./library-path-hints.js";
import {
  catalogItemFromVideoMeta,
  inferCatalogCategory,
  patchCatalogItemsByPath,
  yieldCatalogPumpForUserPatch,
  type CatalogCategory,
  type CatalogItem,
  type CatalogPayload,
} from "./library-catalog.js";
import {
  tmdbGenreNames,
  tmdbImageUrl,
  tmdbMovieCollectionFromDetail,
  tmdbMovieDetail,
  tmdbMovieUsCertification,
  tmdbPreferredLogoUrlForMovie,
  tmdbPreferredLogoUrlForTv,
  tmdbSearchMoviePreferYear,
  tmdbSearchTvPreferYear,
  tmdbCreditMetaFields,
  tmdbTopCast,
  tmdbTvDetail,
  tmdbTvEpisodeFieldsFromSeasonJson,
  tmdbTvSeasonAndEpisodeFields,
  tmdbTvSeasonDetailCached,
  tmdbTvSeasonPostersFromDetail,
  tmdbTvUsContentRating,
  tmdbVoteAverage,
  tmdbVoteCount,
  scoreMovieCandidates,
  type TmdbMovieSummary,
} from "./tmdb-client.js";
import {
  tvdbBuildEpisodesLookupForPairs,
  tvdbEpisodeDetailsSafe,
  tvdbEpisodeLookupKey,
  tvdbLoadSeriesExtended,
  tvdbResolveSeriesBest,
  tvdbSearchSeriesPreferYear,
  tvdbSearchSeriesSafe,
  scoreTvdbCandidates,
  tvdbSeasonPosterUrls,
  sanitizeTvdbSeriesBackdropUrl,
  type TvdbEpisodeDetails,
} from "./tvdb-client.js";
import {
  resetMetadataApplyCancel,
  throwIfMetadataApplyCancelled,
} from "./metadata-apply-cancel.js";
import {
  beginMetadataApplyMutation,
  getMetadataApplyMutationDepth,
  endMetadataApplyMutation,
} from "./metadata-apply-active.js";
import {
  normalizeLibraryCatalogRelPath,
  libraryMetadataCacheKey,
} from "./library-catalog-path.js";
import { moveVideoIntoMusicVideosSiblingFolder } from "./library-music-video-silo-move.js";
import { metadataCacheGet, metadataCacheSet } from "./metadata-cache.js";
import { libraryPathToTargetEntry } from "./library-entry-path.js";
import {
  buildImvdbMetadataRecord,
  fileNameLooksLikeMusicVideo,
  imvdbAppKeyConfigured,
  imvdbMovieRefetchAlways,
  imvdbSearchVideos,
  imvdbSearchVideosFirst,
  imvdbVideoById,
  stemForImvdbSearch,
} from "./imvdb-client.js";
import {
  guessRecordingQuery,
  musicBrainzFlatReleaseRecordings,
  musicBrainzReleaseFrontCoverUrlCached,
  type MbReleaseRecordingRow,
  musicBrainzRecordingMetaById,
  musicBrainzRecordingSearchLucene,
  musicBrainzReleaseSearchLucene,
  musicBrainzArtistSearchCandidates,
  musicBrainzSearchRecordingCandidates,
  resolveMusicFromMusicBrainzSafe,
} from "./musicbrainz-client.js";
import { inferMusicLibraryMeta } from "./library-path-hints.js";
import { tryProbeDurationForVideoMeta } from "./metadata-asset-hydrate.js";

export type MetadataCandidate = {
  source:
    | "tmdb_movie"
    | "tmdb_tv"
    | "tvdb"
    | "imvdb"
    | "musicbrainz"
    | "musicbrainz_release"
    | "musicbrainz_artist";
  id: string;
  label: string;
  sublabel: string | null;
  /** 0–100 relevance vs search hint (rematch UI). */
  matchPercent?: number;
};

/** Normalize raw scores so the best hit is ~100%. */
function scoresToMatchPercents(scores: number[]): number[] {
  if (scores.length === 0) return [];
  const max = Math.max(...scores, 1);
  return scores.map((s) =>
    Math.min(100, Math.max(0, Math.round((s / max) * 100)))
  );
}

export type MetadataPick =
  | { source: "tmdb_movie"; tmdbId: number }
  | { source: "tmdb_tv"; tmdbId: number }
  | { source: "tvdb"; tvdbId: string }
  | { source: "imvdb"; imvdbVideoId: number }
  | {
      source: "musicbrainz";
      recordingMbid: string;
      /** 1-based position on a chosen release (album rematch). */
      trackNumber?: number;
      /** Pin catalog to this release (album rematch). */
      releaseMbid?: string;
      releaseTitle?: string;
      releaseDate?: string;
      /** Prefer over [musicBrainzRecordingMetaById] when set (e.g. from release JSON). */
      durationSec?: number;
    }
  | { source: "musicbrainz_release"; releaseMbid: string }
  | { source: "musicbrainz_artist"; artistMbid: string };

function uniqMovieById(
  rows: { id: number; title: string; release_date?: string }[]
): { id: number; title: string; release_date?: string }[] {
  const seen = new Set<number>();
  const out: { id: number; title: string; release_date?: string }[] = [];
  for (const r of rows) {
    if (!Number.isFinite(r.id) || seen.has(r.id)) continue;
    seen.add(r.id);
    out.push(r);
  }
  return out;
}

function uniqTvTmdb(
  rows: { id: number; name: string; first_air_date?: string }[]
): { id: number; name: string; first_air_date?: string }[] {
  const seen = new Set<number>();
  const out: { id: number; name: string; first_air_date?: string }[] = [];
  for (const r of rows) {
    if (!Number.isFinite(r.id) || seen.has(r.id)) continue;
    seen.add(r.id);
    out.push(r);
  }
  return out;
}

function mergedMovieHintForSearch(
  hint: ParsedVideoHint & { kind: "movie" | "unknown" },
  titleOverride?: string | null
): ParsedVideoHint & { kind: "movie" | "unknown" } {
  const t = titleOverride?.replace(/\s+/g, " ").trim() ?? "";
  if (t.length >= 2) {
    return { ...hint, title: t };
  }
  return hint;
}

function mergedTvHintForSearch(
  hint: ParsedVideoHint & { kind: "tv" },
  titleOverride?: string | null
): ParsedVideoHint & { kind: "tv" } {
  const t = titleOverride?.replace(/\s+/g, " ").trim() ?? "";
  if (t.length >= 2) {
    return { ...hint, title: t };
  }
  return hint;
}

async function movieSearchCandidates(
  hint: ParsedVideoHint & { kind: "movie" | "unknown" },
  titleOverride?: string | null
): Promise<MetadataCandidate[]> {
  const hintForSearch = mergedMovieHintForSearch(hint, titleOverride);
  const rawQ = hintForSearch.title.replace(/\s+/g, " ").trim();
  const year =
    hintForSearch.kind === "movie"
      ? hintForSearch.year
      : extractLooseYearFromTitle(rawQ);
  const q = refineFilmTitleForTmdbSearch(rawQ, hintForSearch);
  const qYearStripped =
    hintForSearch.kind === "unknown" && year != null
      ? stripLooseYearFromTitle(q)
      : q;
  const primaryTerm = qYearStripped.length >= 2 ? qYearStripped : q;

  async function movieSearch(term: string): Promise<TmdbMovieSummary[]> {
    return tmdbSearchMoviePreferYear(term, year);
  }

  let collected: TmdbMovieSummary[] = await movieSearch(primaryTerm);
  if (collected.length === 0 && primaryTerm !== q)
    collected = await movieSearch(q);
  if (collected.length === 0 && q !== rawQ) collected = await movieSearch(rawQ);

  const rows = uniqMovieById(collected).slice(0, 16);
  const searchTerm =
    stripLooseYearFromTitle(primaryTerm).trim() || primaryTerm;
  const scored = scoreMovieCandidates(rows, searchTerm, year);
  const percents = scoresToMatchPercents(scored.map((s) => s.score));
  return scored.map(({ result: r }, i) => ({
    source: "tmdb_movie" as const,
    id: String(r.id),
    label: r.title,
    sublabel: r.release_date?.slice(0, 4) ?? null,
    matchPercent: percents[i],
  }));
}

async function tvSearchCandidates(
  hint: ParsedVideoHint & { kind: "tv" },
  titleOverride?: string | null
): Promise<MetadataCandidate[]> {
  const tvHintForSearch = mergedTvHintForSearch(hint, titleOverride);
  const rawTitle = tvHintForSearch.title.replace(/\s+/g, " ").trim();
  const q = tvShowSearchQueryFromTitle(rawTitle);
  const out: MetadataCandidate[] = [];

  const tvdb = await tvdbSearchSeriesPreferYear(rawTitle);
  for (const t of tvdb.slice(0, 12)) {
    out.push({
      source: "tvdb",
      id: t.tvdbId,
      label: t.name,
      sublabel:
        t.firstAirYear != null ? String(t.firstAirYear) : "TheTVDB",
    });
  }

  const preferY = extractLooseYearFromTitle(rawTitle);
  const tmdb = uniqTvTmdb(await tmdbSearchTvPreferYear(q, preferY)).slice(0, 12);
  for (const r of tmdb) {
    out.push({
      source: "tmdb_tv",
      id: String(r.id),
      label: r.name,
      sublabel: r.first_air_date?.slice(0, 4) ?? "TMDB TV",
    });
  }

  return out;
}

async function tvSearchCandidatesTvdbOnly(
  hint: ParsedVideoHint & { kind: "tv" },
  titleOverride?: string | null
): Promise<MetadataCandidate[]> {
  const tvHintForSearch = mergedTvHintForSearch(hint, titleOverride);
  const rawTitle = tvHintForSearch.title.replace(/\s+/g, " ").trim();
  const preferYear = extractLooseYearFromTitle(rawTitle);
  const searchTerm =
    stripLooseYearFromTitle(rawTitle).trim() ||
    tvShowSearchQueryFromTitle(rawTitle);
  const tvdb = await tvdbSearchSeriesPreferYear(
    titleOverride?.trim() || rawTitle
  );
  const hits = tvdb.slice(0, 16);
  const scored = scoreTvdbCandidates(hits, searchTerm, preferYear);
  const percents = scoresToMatchPercents(scored.map((s) => s.score));
  return scored.map(({ hit: t }, i) => ({
    source: "tvdb" as const,
    id: t.tvdbId,
    label: t.name,
    sublabel:
      t.firstAirYear != null ? String(t.firstAirYear) : "TheTVDB",
    matchPercent: percents[i],
  }));
}

function coerceParsedHintToTv(
  h: ParsedVideoHint
): ParsedVideoHint & { kind: "tv" } {
  if (h.kind === "tv") return h;
  return { kind: "tv", title: h.title };
}

function coerceParsedHintToMovie(
  h: ParsedVideoHint
): ParsedVideoHint & { kind: "movie" | "unknown" } {
  if (h.kind === "movie" || h.kind === "unknown") return h;
  return { kind: "movie", title: h.title };
}

export type MetadataCandidatesPayload =
  | {
      ok: true;
      kind: string;
      candidates: MetadataCandidate[];
      fileName: string;
      searchHint: string;
    }
  | { ok: false; error: string };

function layoutShowTitleForTvSearch(rel: string): string | null {
  const layout = parseStandardTvShowLayout(rel);
  const raw =
    typeof layout.showTitle === "string" ? layout.showTitle.trim() : "";
  if (raw.length < 2) return null;
  if (/add series subfolders/i.test(raw)) return null;
  return raw.replace(/\s+/g, " ").trim();
}

export async function getMetadataCandidatesForPath(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  options?: {
    titleOverride?: string | null;
    musicVideoOnly?: boolean;
    metadataSilo?: CatalogCategory | "music_artist";
  }
): Promise<MetadataCandidatesPayload> {
  const fileName = path.basename(rel.replace(/[/\\]/g, "/"));
  const o = options?.titleOverride?.replace(/\s+/g, " ").trim();
  const titleOverride = o && o.length >= 2 ? o : null;
  const effectiveSilo: CatalogCategory | "music_artist" | undefined =
    options?.metadataSilo ??
    (options?.musicVideoOnly === true ? "music_video" : undefined);

  if (effectiveSilo === "music_artist") {
    if (!isAudioFile(fileName)) {
      return { ok: false, error: "not_an_audio_file" };
    }
    const { pathArtist } = inferMusicLibraryMeta(rel, fileName, entry.label);
    const searchHint = (titleOverride ?? pathArtist ?? fileName)
      .replace(/\s+/g, " ")
      .trim();
    const hits = await musicBrainzArtistSearchCandidates(searchHint, 16);
    const candidates: MetadataCandidate[] = hits.map((h) => ({
      source: "musicbrainz_artist" as const,
      id: h.id,
      label: h.name,
      sublabel: "MusicBrainz artist",
    }));
    return { ok: true, kind: "music", candidates, fileName, searchHint };
  }

  if (effectiveSilo === "music") {
    if (!isAudioFile(fileName)) {
      return { ok: false, error: "not_an_audio_file" };
    }
    const stemRaw = fileName.replace(/\.[^.]+$/, "");
    const stemForMb = refineMusicStemForLookup(stemRaw);
    const lucene = guessRecordingQuery(stemForMb, rel);
    let hits = await musicBrainzRecordingSearchLucene(lucene, 16);
    if (hits.length === 0) {
      hits = await musicBrainzSearchRecordingCandidates(stemForMb, 16);
    }
    const searchHint = (titleOverride ?? stemForMb).replace(/\s+/g, " ").trim();
    const candidates: MetadataCandidate[] = hits.map((h) => ({
      source: "musicbrainz" as const,
      id: h.id,
      label: h.artist ? `${h.artist} — ${h.title}` : h.title,
      sublabel: h.album ?? "MusicBrainz",
    }));
    return { ok: true, kind: "music", candidates, fileName, searchHint };
  }

  if (
    effectiveSilo === "movie" ||
    effectiveSilo === "tv" ||
    effectiveSilo === "music_video"
  ) {
    if (!isVideoFile(fileName) || isAudioFile(fileName)) {
      return { ok: false, error: "not_a_video_file" };
    }
  }

  const analyzed = await analyzeVideoFilePathForMetadata(storage, entry, rel);
  if (!analyzed.ok) return { ok: false, error: analyzed.error };

  const { hint } = analyzed;

  if (effectiveSilo === "music_video") {
    if (!imvdbAppKeyConfigured()) {
      return {
        ok: false,
        error:
          "IMVDB_APP_KEY is not configured. Add it to enable music video rematch.",
      };
    }
    let searchHint = "";
    if (titleOverride) {
      searchHint = titleOverride;
    } else if (hint.kind === "tv") {
      const fromLayout = layoutShowTitleForTvSearch(rel);
      const stem = stemForImvdbSearch(fileName);
      searchHint =
        fromLayout != null && fromLayout.length >= 2 ? fromLayout : stem;
    } else {
      const mh = hint as ParsedVideoHint & { kind: "movie" | "unknown" };
      const stem = stemForImvdbSearch(fileName);
      const titlePart = mh.title.replace(/\s+/g, " ").trim();
      searchHint = stem.length >= 2 ? stem : titlePart;
    }
    searchHint = searchHint.replace(/\s+/g, " ").trim();
    if (searchHint.length < 2) {
      searchHint = fileName.replace(/\.[^.]+$/i, "").trim() || fileName;
    }
    const hits = await imvdbSearchVideos(searchHint, 16);
    const candidates: MetadataCandidate[] = hits.map((h) => ({
      source: "imvdb" as const,
      id: String(h.id),
      label:
        h.artistNames.length > 0
          ? `${h.artistNames.join(", ")} — ${h.songTitle}`
          : h.songTitle,
      sublabel: h.year != null ? String(h.year) : "IMVDb",
    }));
    return {
      ok: true,
      kind: "music_video",
      candidates,
      fileName,
      searchHint,
    };
  }

  if (effectiveSilo === "tv") {
    const hintTv = coerceParsedHintToTv(hint);
    const fromLayout = layoutShowTitleForTvSearch(rel);
    const hintForSearch: ParsedVideoHint & { kind: "tv" } =
      fromLayout != null ? { ...hintTv, title: fromLayout } : hintTv;
    const searchHint = fromLayout ?? hintTv.title.replace(/\s+/g, " ").trim();
    const candidates = await tvSearchCandidatesTvdbOnly(
      hintForSearch,
      titleOverride
    );
    return { ok: true, kind: "tv", candidates, fileName, searchHint };
  }

  if (effectiveSilo === "movie") {
    const mh = coerceParsedHintToMovie(hint);
    const searchHint = mh.title.replace(/\s+/g, " ").trim();
    const candidates = await movieSearchCandidates(mh, titleOverride);
    return { ok: true, kind: "movie", candidates, fileName, searchHint };
  }

  if (hint.kind === "tv") {
    const fromLayout = layoutShowTitleForTvSearch(rel);
    const hintTv = hint as ParsedVideoHint & { kind: "tv" };
    const hintForSearch: ParsedVideoHint & { kind: "tv" } =
      fromLayout != null ? { ...hintTv, title: fromLayout } : hintTv;
    const searchHint = fromLayout ?? hintTv.title.replace(/\s+/g, " ").trim();
    const candidates = await tvSearchCandidates(hintForSearch, titleOverride);
    return { ok: true, kind: "tv", candidates, fileName, searchHint };
  }
  const mh = hint as ParsedVideoHint & { kind: "movie" | "unknown" };
  const searchHint = mh.title.replace(/\s+/g, " ").trim();
  const candidates = await movieSearchCandidates(mh, titleOverride);
  return { ok: true, kind: "movie", candidates, fileName, searchHint };
}

function buildDefaultMusicReleaseLuceneQuery(
  audioPaths: string[],
  pathArtist: string | null,
  pathAlbum: string | null
): string {
  const album =
    pathAlbum &&
    pathAlbum.length >= 2 &&
    !/^sorted ·/i.test(pathAlbum) &&
    pathAlbum !== "Singles"
      ? pathAlbum
      : null;
  const artist =
    pathArtist && pathArtist.length >= 2 ? pathArtist : null;
  const esc = (s: string) => s.replace(/"/g, '\\"').slice(0, 120);
  if (album && artist) {
    return `release:"${esc(album)}" AND artist:"${esc(artist)}"`;
  }
  if (album) return `release:"${esc(album)}"`;
  if (artist) return `artist:"${esc(artist)}"`;
  const p0 = audioPaths[0]!.replace(/\\/g, "/");
  const dir = path.posix.dirname(p0);
  const folder = path.posix.basename(dir).replace(/[._]+/g, " ").trim();
  if (folder.length >= 2) {
    return `release:"${esc(folder)}"`;
  }
  const stem = path
    .basename(p0)
    .replace(/\.[^.]+$/i, "")
    .replace(/[._]+/g, " ")
    .trim();
  return `release:"${esc(stem || "album")}"`;
}

function musicRelPathOrderKey(rel: string): number {
  const base = path.basename(rel).replace(/\.[^.]+$/i, "");
  const m = /^\s*(\d{1,3})\b/.exec(base);
  if (m) return parseInt(m[1]!, 10);
  const m2 = /\s[-–—]\s*(\d{1,3})\s+/.exec(base.replace(/_/g, " "));
  if (m2) return parseInt(m2[1]!, 10);
  return 10_000;
}

function sortMusicRelPathsForAlbum(paths: string[]): string[] {
  const arr = [...paths];
  arr.sort((a, b) => {
    const d = musicRelPathOrderKey(a) - musicRelPathOrderKey(b);
    if (d !== 0) return d;
    return a.localeCompare(b);
  });
  return arr;
}

function normMusicMatchTitle(s: string): string {
  return s
    .toLowerCase()
    .replace(/['’]/g, "")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

function pairLocalPathsToMbReleaseRows(
  sortedLocal: string[],
  rows: MbReleaseRecordingRow[]
): {
  rel: string;
  recordingId: string;
  trackNumber: number;
  durationSec?: number;
}[] {
  if (sortedLocal.length === rows.length) {
    return sortedLocal.map((rel, i) => ({
      rel,
      recordingId: rows[i]!.recordingId,
      trackNumber: rows[i]!.index,
      durationSec: rows[i]!.durationSec,
    }));
  }
  const pairs: {
    rel: string;
    recordingId: string;
    trackNumber: number;
    durationSec?: number;
  }[] = [];
  const used = new Set<number>();
  for (const rel of sortedLocal) {
    const stem = refineMusicStemForLookup(
      path.basename(rel).replace(/\.[^.]+$/i, "")
    );
    const want = normMusicMatchTitle(stem);
    let bestI = -1;
    let bestRank = -1;
    for (let i = 0; i < rows.length; i++) {
      if (used.has(i)) continue;
      const mbT = normMusicMatchTitle(rows[i]!.title);
      let rank = 0;
      if (want.length >= 4 && mbT === want) rank = 100;
      else if (want.length >= 4 && mbT.includes(want)) rank = 80;
      else if (want.length >= 4 && want.includes(mbT) && mbT.length >= 4)
        rank = 60;
      else if (
        want.length >= 6 &&
        (mbT.includes(want.slice(0, 8)) || want.includes(mbT.slice(0, 8)))
      )
        rank = 40;
      if (rank > bestRank) {
        bestRank = rank;
        bestI = i;
      }
    }
    if (bestI < 0 || bestRank < 40) {
      for (let i = 0; i < rows.length; i++) {
        if (used.has(i)) continue;
        bestI = i;
        bestRank = 1;
        break;
      }
    }
    if (bestI < 0) break;
    used.add(bestI);
    pairs.push({
      rel,
      recordingId: rows[bestI]!.recordingId,
      trackNumber: rows[bestI]!.index,
      durationSec: rows[bestI]!.durationSec,
    });
  }
  return pairs;
}

async function applyMusicbrainzArtistPickToPaths(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  norm: string[],
  artistMbid: string,
  options?: ApplyMetadataOptions
): Promise<CatalogPayload | null> {
  const onProgress = options?.onProgress;
  const audio = norm.filter((p) => isAudioFile(path.basename(p)));
  if (audio.length === 0) {
    throw new Error("no_audio_paths_for_artist_apply");
  }
  const total = audio.length;
  onProgress?.(0, total, "Applying artist MBID…");
  const updates: Array<{ root: number; path: string; item: CatalogItem }> = [];
  let done = 0;
  for (const rel of audio) {
    throwIfMetadataApplyCancelled();
    const cacheKey = libraryMetadataCacheKey(entry.id, rel);
    const cached =
      (await metadataCacheGet<Record<string, unknown>>(cacheKey)) ?? {};
    const meta: Record<string, unknown> = {
      ...cached,
      musicArtistMbid: artistMbid,
      manualPick: true,
      manualPickScope: "music_artist",
    };
    attachLibraryMetaSchema(meta);
    await metadataCacheSet(cacheKey, meta);
    const base = path.basename(rel.replace(/[/\\]/g, "/"));
    updates.push({
      root: entry.id,
      path: rel,
      item: catalogItemFromVideoMeta(
        entry.id,
        rel,
        base,
        "music",
        meta,
        typeof cached.size === "number" ? cached.size : undefined
      ),
    });
    done++;
    onProgress?.(done, total, `Artist: ${done}/${total}`);
  }
  onProgress?.(total, total, "Saving catalog…");
  return patchCatalogItemsByPath(updates);
}

async function applyMusicbrainzReleasePickToPaths(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  norm: string[],
  releaseMbid: string,
  options?: ApplyMetadataOptions
): Promise<CatalogPayload | null> {
  const onProgress = options?.onProgress;
  const audio = norm.filter((p) => isAudioFile(path.basename(p)));
  if (audio.length === 0) {
    throw new Error("no_audio_paths_for_release_apply");
  }
  const { rows, releaseTitle, releaseDate } =
    await musicBrainzFlatReleaseRecordings(releaseMbid);
  if (rows.length === 0) {
    throw new Error(`MusicBrainz release has no tracks: ${releaseMbid}`);
  }
  const sortedLocal = sortMusicRelPathsForAlbum(audio);
  const pairs = pairLocalPathsToMbReleaseRows(sortedLocal, rows);
  if (pairs.length === 0) {
    throw new Error("could_not_match_local_files_to_release_tracks");
  }
  const total = pairs.length;
  onProgress?.(
    0,
    total,
    releaseTitle ? `Release: ${releaseTitle}` : "MusicBrainz release…"
  );
  const updates: Array<{ root: number; path: string; item: CatalogItem }> = [];
  let done = 0;
  for (const { rel, recordingId, trackNumber, durationSec } of pairs) {
    throwIfMetadataApplyCancelled();
    const item = await applyPickToSinglePath(
      storage,
      entry,
      rel,
      {
        source: "musicbrainz",
        recordingMbid: recordingId,
        trackNumber,
        releaseMbid: releaseMbid,
        releaseTitle: releaseTitle || undefined,
        releaseDate,
        durationSec,
      },
      { deferHeavyHydration: done + 1 < pairs.length }
    );
    updates.push({ root: entry.id, path: rel, item });
    done++;
    onProgress?.(done, total, `MusicBrainz: applied track ${done}/${total}`);
    if (pairs.length > 1) await cooperativeMetadataApplyYieldBulk();
  }
  onProgress?.(total, total, "Saving catalog…");
  return patchCatalogItemsByPath(updates);
}

/**
 * Music tab: **release** candidates for album rematch (one or more audio paths).
 */
export async function getMusicAlbumReleaseCandidatesForPaths(
  _storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  relPaths: string[],
  titleOverride: string | null
): Promise<MetadataCandidatesPayload> {
  const norms = [
    ...new Set(relPaths.map((p) => normalizeLibraryCatalogRelPath(p)).filter(Boolean)),
  ];
  const audio = norms.filter((p) => isAudioFile(path.basename(p)));
  if (audio.length < 1) {
    return { ok: false, error: "music_album_requires_audio_path" };
  }
  const first = audio[0]!;
  const fn = path.basename(first);
  const { pathArtist, pathAlbum } = inferMusicLibraryMeta(first, fn, entry.label);
  const o = titleOverride?.replace(/\s+/g, " ").trim();
  let lucene =
    o && o.length >= 2
      ? /:\s*"|\bAND\b|\bOR\b/i.test(o)
        ? o
        : `release:"${o.replace(/"/g, '\\"').slice(0, 160)}"`
      : buildDefaultMusicReleaseLuceneQuery(audio, pathArtist, pathAlbum);
  lucene = lucene.replace(/\s+/g, " ").trim();
  if (lucene.length < 2) {
    lucene = `release:"${fn.replace(/\.[^.]+$/i, "").replace(/"/g, '\\"').slice(0, 80)}"`;
  }
  let hits = await musicBrainzReleaseSearchLucene(lucene, 16);
  if (
    hits.length === 0 &&
    pathAlbum &&
    pathAlbum.length >= 3 &&
    pathAlbum !== "Singles" &&
    !/^sorted ·/i.test(pathAlbum)
  ) {
    hits = await musicBrainzReleaseSearchLucene(
      `release:"${pathAlbum.replace(/"/g, '\\"').slice(0, 180)}"`,
      16
    );
  }
  if (hits.length === 0 && pathArtist && pathArtist.length >= 2) {
    hits = await musicBrainzReleaseSearchLucene(
      `artist:"${pathArtist.replace(/"/g, '\\"').slice(0, 120)}"`,
      12
    );
  }
  const candidates: MetadataCandidate[] = hits.map((h) => ({
    source: "musicbrainz_release",
    id: h.id,
    label: h.artist ? `${h.artist} — ${h.title}` : h.title,
    sublabel: h.date?.slice(0, 4) ?? "MusicBrainz release",
  }));
  const searchHint = (o?.length ? o : lucene).slice(0, 200);
  return {
    ok: true,
    kind: "music_album",
    candidates,
    fileName: fn,
    searchHint,
  };
}

/**
 * Lightweight TMDB/TVDB search for rematch UI (no SMB path read).
 */
export async function searchMetadataQuick(
  source:
    | "tvdb"
    | "tmdb_movie"
    | "tmdb_tv"
    | "imvdb"
    | "musicbrainz"
    | "musicbrainz_release"
    | "musicbrainz_artist",
  query: string
): Promise<
  { ok: true; candidates: MetadataCandidate[] } | { ok: false; error: string }
> {
  const raw = query.replace(/\s+/g, " ").trim();
  if (raw.length < 2) {
    return { ok: true, candidates: [] };
  }
  try {
    if (source === "musicbrainz_artist") {
      const hits = await musicBrainzArtistSearchCandidates(raw, 12);
      return {
        ok: true,
        candidates: hits.map((h) => ({
          source: "musicbrainz_artist" as const,
          id: h.id,
          label: h.name,
          sublabel: "MusicBrainz",
        })),
      };
    }
    if (source === "musicbrainz_release") {
      const q = /:\s*"|\bAND\b|\bOR\b/i.test(raw)
        ? raw
        : `release:"${raw.replace(/"/g, '\\"').slice(0, 160)}"`;
      const hits = await musicBrainzReleaseSearchLucene(q, 12);
      return {
        ok: true,
        candidates: hits.map((h) => ({
          source: "musicbrainz_release" as const,
          id: h.id,
          label: h.artist ? `${h.artist} — ${h.title}` : h.title,
          sublabel: h.date?.slice(0, 4) ?? "MusicBrainz",
        })),
      };
    }
    if (source === "musicbrainz") {
      const hits = await musicBrainzSearchRecordingCandidates(raw, 12);
      return {
        ok: true,
        candidates: hits.map((h) => ({
          source: "musicbrainz" as const,
          id: h.id,
          label: h.artist ? `${h.artist} — ${h.title}` : h.title,
          sublabel: h.album ?? "MusicBrainz",
        })),
      };
    }
    if (source === "imvdb") {
      if (!imvdbAppKeyConfigured()) {
        return {
          ok: false,
          error:
            "IMVDB_APP_KEY is not configured. Add it to enable IMVDb search.",
        };
      }
      const hits = await imvdbSearchVideos(raw, 12);
      return {
        ok: true,
        candidates: hits.map((h) => ({
          source: "imvdb" as const,
          id: String(h.id),
          label:
            h.artistNames.length > 0
              ? `${h.artistNames.join(", ")} — ${h.songTitle}`
              : h.songTitle,
          sublabel: h.year != null ? String(h.year) : "IMVDb",
        })),
      };
    }
    if (source === "tvdb") {
      const preferYear = extractLooseYearFromTitle(raw);
      const searchTerm =
        stripLooseYearFromTitle(raw).trim() ||
        tvShowSearchQueryFromTitle(raw);
      const tvdb = await tvdbSearchSeriesPreferYear(raw);
      const hits = tvdb.slice(0, 12);
      const scored = scoreTvdbCandidates(hits, searchTerm, preferYear);
      const percents = scoresToMatchPercents(scored.map((s) => s.score));
      const candidates: MetadataCandidate[] = scored.map(({ hit: t }, i) => ({
        source: "tvdb" as const,
        id: t.tvdbId,
        label: t.name,
        sublabel:
          t.firstAirYear != null ? String(t.firstAirYear) : "TheTVDB",
        matchPercent: percents[i],
      }));
      return { ok: true, candidates };
    }
    if (source === "tmdb_movie") {
      const year = extractLooseYearFromTitle(raw);
      const term = refineFilmTitleForTmdbSearch(
        year != null ? stripLooseYearFromTitle(raw).trim() || raw : raw,
        { kind: "unknown" }
      );
      const movieRows = uniqMovieById(
        await tmdbSearchMoviePreferYear(term, year)
      ).slice(0, 12);
      const searchTerm = stripLooseYearFromTitle(term).trim() || term;
      const scored = scoreMovieCandidates(movieRows, searchTerm, year);
      const percents = scoresToMatchPercents(scored.map((s) => s.score));
      return {
        ok: true,
        candidates: scored.map(({ result: r }, i) => ({
          source: "tmdb_movie" as const,
          id: String(r.id),
          label: r.title,
          sublabel: r.release_date?.slice(0, 4) ?? null,
          matchPercent: percents[i],
        })),
      };
    }
    const tvQuery = tvShowSearchQueryFromTitle(raw);
    const preferY = extractLooseYearFromTitle(raw);
    const tmdb = uniqTvTmdb(
      await tmdbSearchTvPreferYear(tvQuery, preferY)
    ).slice(0, 12);
    return {
      ok: true,
      candidates: tmdb.map((r) => ({
        source: "tmdb_tv" as const,
        id: String(r.id),
        label: r.name,
        sublabel: r.first_air_date?.slice(0, 4) ?? "TMDB TV",
      })),
    };
  } catch (e) {
    return { ok: false, error: formatUnknownError(e) };
  }
}

async function buildMovieMetaFromTmdbId(
  tmdbId: number,
  rel: string
): Promise<Record<string, unknown>> {
  const [detail, logoUrl] = await Promise.all([
    tmdbMovieDetail(tmdbId),
    tmdbPreferredLogoUrlForMovie(tmdbId),
  ]);
  return movieMetaRecordFromDetail(detail, tmdbId, rel, logoUrl);
}

function tvMetaRecordFromDetailAndExtras(
  detail: any,
  tmdbId: number,
  hint: ParsedVideoHint & { kind: "tv" },
  rel: string,
  tvExtras: {
    seasonPosters?: { season: number; posterUrl: string }[];
    episodeTitle?: string | null;
    episodeOverview?: string | null;
    episodeStillUrl?: string | null;
    episodeAirDate?: string | null;
  },
  logoUrl?: string | null
): Record<string, unknown> {
  const showName = String(detail.name ?? "").trim() || hint.title;
  const genreNames = tmdbGenreNames(detail);
  const genres = genreNames.length > 0 ? genreNames.join(", ") : null;
  const {
    seasonPosters,
    episodeTitle: epFromApi,
    episodeOverview,
    episodeStillUrl,
    episodeAirDate,
  } = tvExtras;
  return {
    source: "tmdb",
    kind: "tv",
    relPath: rel,
    tmdbId,
    title: showName,
    tvShowTitle: showName,
    overview: detail.overview ?? null,
    posterUrl: tmdbImageUrl(detail.poster_path, "w500"),
    backdropUrl: tmdbImageUrl(detail.backdrop_path, "w780"),
    season: hint.season ?? null,
    episode: hint.episode ?? null,
    episodeTitle: epFromApi ?? hint.episodeTitle ?? null,
    ...(episodeOverview ? { episodeOverview } : {}),
    ...(episodeStillUrl ? { episodeStillUrl } : {}),
    ...(episodeAirDate ? { episodeAirDate } : {}),
    genres,
    genre: genres,
    genreNames,
    voteAverage: tmdbVoteAverage(detail),
    voteCount: tmdbVoteCount(detail),
    contentRating: tmdbTvUsContentRating(detail),
    tagline:
      typeof detail.tagline === "string" && detail.tagline.trim()
        ? detail.tagline.trim()
        : null,
    topCast: tmdbTopCast(detail, 16),
    ...tmdbCreditMetaFields(detail),
    firstAirDate: detail.first_air_date ?? null,
    ...(seasonPosters != null && seasonPosters.length > 0 ? { seasonPosters } : {}),
    ...(logoUrl ? { logoUrl } : {}),
    manualPick: true,
    unmatched: false,
  };
}

async function applyTvdbHeroBackgroundToTvMeta(
  meta: Record<string, unknown>
): Promise<void> {
  if (String(meta.kind ?? "").toLowerCase() !== "tv") return;
  if (!(process.env.TVDB_API_KEY ?? "").trim()) return;
  const showName = String(meta.tvShowTitle ?? meta.title ?? "").trim();
  if (!showName) return;
  const preferYear =
    extractLooseYearFromTitle(showName) ??
    (typeof meta.firstAirDate === "string" && meta.firstAirDate.length >= 4
      ? Number(meta.firstAirDate.slice(0, 4))
      : undefined);
  try {
  const tv = await tvdbResolveSeriesBest(showName, preferYear);
    const bg = sanitizeTvdbSeriesBackdropUrl(tv?.backdropUrl);
    if (bg) {
      meta.backdropUrl = bg;
      delete meta.backdropLocalKey;
    }
  } catch (e) {
    console.warn(
      "[Home Cinema] TVDB hero background lookup failed (metadata apply continues):",
      e instanceof Error ? e.message : e
    );
  }
}

async function buildTvMetaFromTmdbId(
  tmdbId: number,
  hint: ParsedVideoHint & { kind: "tv" },
  rel: string
): Promise<Record<string, unknown>> {
  const [detail, logoUrl] = await Promise.all([
    tmdbTvDetail(tmdbId),
    tmdbPreferredLogoUrlForTv(tmdbId),
  ]);
  const tvExtras = await tmdbTvSeasonAndEpisodeFields(tmdbId, detail, hint);
  const meta = tvMetaRecordFromDetailAndExtras(
    detail,
    tmdbId,
    hint,
    rel,
    tvExtras,
    logoUrl
  );
  await applyTvdbHeroBackgroundToTvMeta(meta);
  return meta;
}

function movieMetaRecordFromDetail(
  detail: any,
  tmdbId: number,
  rel: string,
  logoUrl?: string | null
): Record<string, unknown> {
  const genreNames = tmdbGenreNames(detail);
  const genres = genreNames.length > 0 ? genreNames.join(", ") : null;
  const collection = tmdbMovieCollectionFromDetail(detail);
  return {
    source: "tmdb",
    kind: "movie",
    relPath: rel,
    tmdbId,
    ...(collection ?? {}),
    title: detail.title ?? "Unknown",
    year: detail.release_date
      ? Number(String(detail.release_date).slice(0, 4))
      : null,
    releaseDate: detail.release_date ?? null,
    overview: detail.overview ?? null,
    posterUrl: tmdbImageUrl(detail.poster_path, "w500"),
    backdropUrl: tmdbImageUrl(detail.backdrop_path, "w780"),
    runtime: detail.runtime ?? null,
    genres,
    genre: genres,
    genreNames,
    voteAverage: tmdbVoteAverage(detail),
    voteCount: tmdbVoteCount(detail),
    contentRating: tmdbMovieUsCertification(detail),
    tagline:
      typeof detail.tagline === "string" && detail.tagline.trim()
        ? detail.tagline.trim()
        : null,
    topCast: tmdbTopCast(detail, 16),
    ...tmdbCreditMetaFields(detail),
    manualPick: true,
    unmatched: false,
    ...(logoUrl ? { logoUrl } : {}),
  };
}

async function tvMetaRecordFromTvdbResolved(
  tv: {
    tvdbId: string;
    name: string;
    posterUrl: string | null;
    backdropUrl: string | null;
    overview: string | null;
    logoUrl?: string | null;
  },
  hint: ParsedVideoHint & { kind: "tv" },
  rel: string,
  seasonPosters?: { season: number; posterUrl: string }[],
  episodeLookup?: ReadonlyMap<string, TvdbEpisodeDetails> | null,
  options?: { allowLiveEpisodeFetch?: boolean }
): Promise<Record<string, unknown>> {
  const allowLiveEpisodeFetch = options?.allowLiveEpisodeFetch !== false;
  const snRaw = hint.season;
  const enRaw = hint.episode;
  let episodeTitle: string | null =
    typeof hint.episodeTitle === "string" && hint.episodeTitle.trim()
      ? hint.episodeTitle.trim()
      : null;
  let episodeOverview: string | null = null;
  let episodeStillUrl: string | null = null;
  if (
    snRaw != null &&
    enRaw != null &&
    Number.isFinite(Number(snRaw)) &&
    Number.isFinite(Number(enRaw))
  ) {
    const sn = Math.floor(Number(snRaw));
    const en = Math.floor(Number(enRaw));
    let det: TvdbEpisodeDetails | null = null;
    if (episodeLookup && episodeLookup.size > 0) {
      det = episodeLookup.get(tvdbEpisodeLookupKey(sn, en)) ?? null;
    }
    if (det == null && allowLiveEpisodeFetch) {
      det = await tvdbEpisodeDetailsSafe(tv.tvdbId, sn, en);
    }
    if (det?.name && det.name.trim()) {
      episodeTitle = det.name.trim();
    }
    if (det?.overview && det.overview.trim()) {
      episodeOverview = det.overview.trim();
    }
    if (det?.image && det.image.startsWith("http")) {
      episodeStillUrl = det.image.trim();
    }
  }
  return {
    source: "tvdb",
    kind: "tv",
    relPath: rel,
    tvdbId: tv.tvdbId,
    title: tv.name,
    tvShowTitle: tv.name,
    ...(tv.logoUrl ? { logoUrl: tv.logoUrl } : {}),
    overview: tv.overview,
    posterUrl: tv.posterUrl,
    backdropUrl: tv.backdropUrl,
    season: hint.season ?? null,
    episode: hint.episode ?? null,
    episodeTitle,
    ...(episodeOverview ? { episodeOverview } : {}),
    ...(episodeStillUrl ? { episodeStillUrl } : {}),
    ...(seasonPosters && seasonPosters.length > 0 ? { seasonPosters } : {}),
    manualPick: true,
    unmatched: false,
  };
}

async function buildTvMetaFromTvdbId(
  tvdbId: string,
  hint: ParsedVideoHint & { kind: "tv" },
  rel: string
): Promise<Record<string, unknown>> {
  const bundle = await tvdbLoadSeriesExtended(tvdbId);
  if (!bundle) {
    throw new Error("TVDB series not found for id " + tvdbId);
  }
  const sp = await tvdbSeasonPosterUrls(tvdbId, {
    extendedJson: bundle.raw,
  });
  const seasonPosters =
    sp.length > 0
      ? sp.map((p) => ({ season: p.season, posterUrl: p.posterUrl }))
      : undefined;
  return tvMetaRecordFromTvdbResolved(
    bundle.resolved,
    hint,
    rel,
    seasonPosters,
    null,
    { allowLiveEpisodeFetch: true }
  );
}

/**
 * One SMB tree share is typically a single TCP session; parallel list/stat here caused
 * `request_timeout` from @awo00/smb2 when the NAS serialized I/O. Keep serial; tune via env if needed.
 */
const SMB_APPLY_PARSE_CONCURRENCY = (() => {
  const raw = (process.env.SMB_APPLY_PARSE_CONCURRENCY ?? "").trim();
  const n = raw === "" ? NaN : Number(raw);
  if (Number.isFinite(n) && n >= 1 && n <= 8) return Math.floor(n);
  /** Default 2: balance NAS SMB2 serialization vs long apply jobs (set to 1 if timeouts). */
  return 2;
})();

const TMDB_SEASON_APPLY_PREFETCH_CONCURRENCY = (() => {
  const raw = (process.env.TMDB_SEASON_APPLY_PREFETCH_CONCURRENCY ?? "").trim();
  const n = raw === "" ? NaN : Number(raw);
  if (Number.isFinite(n) && n >= 1 && n <= 12) return Math.floor(n);
  return 6;
})();

async function mapPool<T, R>(
  items: T[],
  concurrency: number,
  fn: (item: T, index: number) => Promise<R>
): Promise<R[]> {
  const results: R[] = new Array(items.length);
  let next = 0;
  const worker = async () => {
    while (true) {
      const i = next++;
      if (i >= items.length) break;
      results[i] = await fn(items[i]!, i);
    }
  };
  const n = Math.max(1, Math.min(concurrency, items.length));
  await Promise.all(Array.from({ length: n }, () => worker()));
  return results;
}

async function applyPickToSinglePath(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  rel: string,
  pick: MetadataPick,
  opts?: { deferHeavyHydration?: boolean }
): Promise<CatalogItem> {
  const normRel = normalizeLibraryCatalogRelPath(rel);
  const cacheKey = libraryMetadataCacheKey(entry.id, normRel);
  const fileName = path.basename(normRel.replace(/[/\\]/g, "/"));

  if (pick.source === "musicbrainz") {
    if (!isAudioFile(fileName)) {
      throw new Error("MusicBrainz pick applies to audio files only");
    }
    const mbPick = pick;
    const target = libraryPathToTargetEntry(entry, normRel);
    let fileSize: number | null = null;
    try {
      fileSize = (await storage.stat(target)).size;
    } catch {
      fileSize = null;
    }
    const mbMeta = await musicBrainzRecordingMetaById(
      mbPick.recordingMbid,
      normRel
    );
    const stemRaw = fileName.replace(/\.[^.]+$/, "");
    const stemForMb = refineMusicStemForLookup(stemRaw);
    const stem = stemRaw.replace(/[._]+/g, " ").trim();
    const { pathArtist, pathAlbum } = inferMusicLibraryMeta(
      normRel,
      fileName,
      entry.label
    );
    const ext = fileName.includes(".")
      ? fileName.split(".").pop()!.toLowerCase()
      : null;

    const relMbid = mbPick.releaseMbid?.trim();
    const useReleaseMbid =
      relMbid && /^[0-9a-f-]{36}$/i.test(relMbid) ? relMbid : null;
    let posterUrl: string | null = mbMeta.posterUrl ?? null;
    if (useReleaseMbid) {
      const art = await musicBrainzReleaseFrontCoverUrlCached(useReleaseMbid);
      if (art) posterUrl = art;
    }
    const albumTitle =
      (mbPick.releaseTitle?.trim() ?? "").length >= 1
        ? mbPick.releaseTitle!.trim()
        : mbMeta.album ?? null;
    const releaseDateFinal =
      (mbPick.releaseDate?.trim() ?? "").length >= 1
        ? mbPick.releaseDate!.trim()
        : mbMeta.releaseDate;
    const trackNum =
      mbPick.trackNumber != null &&
      Number.isFinite(Number(mbPick.trackNumber)) &&
      Number(mbPick.trackNumber) > 0
        ? Math.floor(Number(mbPick.trackNumber))
        : undefined;
    let durationSec: number | undefined;
    if (
      mbPick.durationSec != null &&
      Number.isFinite(mbPick.durationSec) &&
      mbPick.durationSec > 0
    ) {
      durationSec = mbPick.durationSec;
    } else if (
      mbMeta.durationSec != null &&
      Number.isFinite(mbMeta.durationSec) &&
      mbMeta.durationSec > 0
    ) {
      durationSec = mbMeta.durationSec;
    }

    const meta: Record<string, unknown> = {
      source: mbMeta.unmatched ? "local" : "musicbrainz",
      kind: "music",
      title: mbMeta.title || stemForMb || stem || fileName,
      artist: mbMeta.artist ?? null,
      album: albumTitle,
      pathArtist: pathArtist ?? null,
      pathAlbum: pathAlbum ?? null,
      genre: null,
      fileExtension: ext,
      overview: null,
      posterUrl,
      unmatched: mbMeta.unmatched,
      smbRoot: entry.id,
      smbPath: normRel,
      posterThumb: posterUrl ?? tmdbImageUrl(null),
      size: fileSize,
      manualPick: true,
      musicRecordingMbid: mbPick.recordingMbid,
      musicArtistMbid: mbMeta.artistMbid ?? null,
      musicReleaseMbid: useReleaseMbid ?? mbMeta.releaseMbid ?? null,
      musicReleaseDate: releaseDateFinal ?? null,
    };
    if (trackNum != null) meta["trackNumber"] = trackNum;
    if (durationSec != null) meta["durationSec"] = durationSec;

    await tryProbeDurationForVideoMeta(meta, entry, normRel, fileName);

    await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, normRel, fileName, {
      deferHeavyHydration: opts?.deferHeavyHydration === true,
    });
    return catalogItemFromVideoMeta(
      entry.id,
      normRel,
      fileName,
      "music",
      meta,
      fileSize ?? undefined
    );
  }

  const parsed = await parseVideoHintForPath(storage, entry, normRel);
  if (!parsed) {
    throw new Error("Could not parse video path for metadata");
  }
  const { hint, base, fileSize } = parsed;
  const category = inferCatalogCategory(entry, normRel, base);

  let meta: Record<string, unknown>;
  if (pick.source === "tmdb_movie") {
    if (hint.kind === "tv") {
      throw new Error("This file is treated as TV; pick a TV series candidate");
    }
    meta = await buildMovieMetaFromTmdbId(pick.tmdbId, normRel);
  } else if (pick.source === "tmdb_tv") {
    if (hint.kind !== "tv") {
      throw new Error("This file is treated as a movie; pick a movie candidate");
    }
    meta = await buildTvMetaFromTmdbId(pick.tmdbId, hint, normRel);
  } else if (pick.source === "imvdb") {
    const hit = await imvdbVideoById(pick.imvdbVideoId);
    if (!hit) {
      throw new Error(`IMVDb video not found for id ${pick.imvdbVideoId}`);
    }
    meta = { ...buildImvdbMetadataRecord(hit, normRel, entry.id, fileSize), manualPick: true };
    const prev = await metadataCacheGet<Record<string, unknown>>(cacheKey);
    if (prev != null && prev["pinnedMusicVideo"] === true) {
      meta = { ...meta, pinnedMusicVideo: true };
    }
    const mbStem =
      hit.artistNames.length > 0
        ? `${hit.artistNames[0]} - ${hit.songTitle}`
        : stemForImvdbSearch(fileName);
    try {
      const mb = await resolveMusicFromMusicBrainzSafe(mbStem, normRel);
      if (!mb.unmatched) {
        if (mb.artist) meta.artist = mb.artist;
        if (mb.album) meta.album = mb.album;
        const curPoster =
          typeof meta.posterUrl === "string" ? meta.posterUrl.trim() : "";
        if (!curPoster && mb.posterUrl) {
          meta.posterUrl = mb.posterUrl;
        }
      }
    } catch {
      /* MusicBrainz enrichment is best-effort */
    }
  } else if (pick.source === "tvdb") {
    if (hint.kind !== "tv") {
      throw new Error("This file is treated as a movie; pick a movie candidate");
    }
    meta = await buildTvMetaFromTvdbId(pick.tvdbId, hint, normRel);
  } else {
    throw new Error(
      `applyPickToSinglePath: unsupported pick source "${(pick as { source: string }).source}"`
    );
  }

  meta = {
    ...meta,
    smbRoot: entry.id,
    smbPath: normRel,
    posterThumb: meta.posterUrl ?? tmdbImageUrl(null),
    size: fileSize,
    manualPick: true,
  };

  await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, normRel, base, {
    deferHeavyHydration: opts?.deferHeavyHydration === true,
    storage,
  });

  return catalogItemFromVideoMeta(
    entry.id,
    normRel,
    base,
    category,
    meta,
    fileSize ?? undefined
  );
}

function resolveForceAutoResolveSilo(
  opts?: {
    musicVideoOnly?: boolean;
    metadataSilo?: CatalogCategory | "music_artist";
  }
): CatalogCategory | undefined {
  const s = opts?.metadataSilo;
  if (s === "music_artist") return "music";
  if (s === "movie" || s === "tv" || s === "music" || s === "music_video") {
    return s;
  }
  if (opts?.musicVideoOnly === true) return "music_video";
  return undefined;
}

/**
 * Re-run automatic TMDB/TVDB/MusicBrainz resolution from the file path, write metadata cache,
 * and patch catalog rows. Ignores [manualPick] locks (overwrites user-fixed metadata).
 */
export async function forceAutoResolveSmbPathsAndPatchCatalog(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  pathsRaw: string[],
  opts?: {
    musicVideoOnly?: boolean;
    metadataSilo?: CatalogCategory | "music_artist";
  }
): Promise<CatalogPayload | null> {
  resetMetadataApplyCancel();
  const norms = [
    ...new Set(pathsRaw.map((p) => normalizeLibraryCatalogRelPath(p)).filter(Boolean)),
  ];
  if (norms.length === 0) return null;
  const silo = resolveForceAutoResolveSilo(opts);
  const updates: Array<{ root: number; path: string; item: CatalogItem }> = [];
  for (const normRel of norms) {
    const base = path.basename(normRel.replace(/[/\\]/g, "/"));
    if (!isVideoFile(base) && !isAudioFile(base)) continue;

    if (silo === "music_video") {
      if (!isVideoFile(base) || isAudioFile(base)) {
        continue;
      }
      const meta = await buildLibraryMusicVideoMetadataImvdbOnly(
        storage,
        entry,
        normRel
      );
      const sz = meta["size"];
      const fileSize =
        typeof sz === "number" && Number.isFinite(sz) ? sz : undefined;
      updates.push({
        root: entry.id,
        path: normRel,
        item: catalogItemFromVideoMeta(
          entry.id,
          normRel,
          base,
          "music_video",
          meta,
          fileSize
        ),
      });
      continue;
    }

    if (silo === "movie") {
      if (!isVideoFile(base) || isAudioFile(base)) continue;
      const meta = await buildLibraryMovieMetadataTmdbOnly(
        storage,
        entry,
        normRel
      );
      const sz = meta["size"];
      const fileSize =
        typeof sz === "number" && Number.isFinite(sz) ? sz : undefined;
      updates.push({
        root: entry.id,
        path: normRel,
        item: catalogItemFromVideoMeta(
          entry.id,
          normRel,
          base,
          "movie",
          meta,
          fileSize
        ),
      });
      continue;
    }

    if (silo === "tv") {
      if (!isVideoFile(base) || isAudioFile(base)) continue;
      const meta = await buildLibraryTvMetadataTvdbOnly(storage, entry, normRel);
      const sz = meta["size"];
      const fileSize =
        typeof sz === "number" && Number.isFinite(sz) ? sz : undefined;
      updates.push({
        root: entry.id,
        path: normRel,
        item: catalogItemFromVideoMeta(
          entry.id,
          normRel,
          base,
          "tv",
          meta,
          fileSize
        ),
      });
      continue;
    }

    if (silo === "music") {
      if (!isAudioFile(base)) continue;
      const meta = await buildLibraryMusicMetadataMusicbrainzOnly(
        storage,
        entry,
        normRel
      );
      const sz = meta["size"];
      const fileSize =
        typeof sz === "number" && Number.isFinite(sz) ? sz : undefined;
      updates.push({
        root: entry.id,
        path: normRel,
        item: catalogItemFromVideoMeta(
          entry.id,
          normRel,
          base,
          "music",
          meta,
          fileSize
        ),
      });
      continue;
    }

    const category = inferCatalogCategory(entry, normRel, base);

    /**
     * Re-fetch always runs TMDB/TVDB first. IMVDb is only consulted when that did **not**
     * lock a movie (`tmdbId`), so filenames with “official video” etc. do not override real films.
     * IMVDb still runs for MV-style names (or IMVDB_MOVIE_REFETCH_ALWAYS) when TMDB is unmatched.
     */
    let meta: Record<string, unknown> = await buildLibraryFileMetadata(
      storage,
      entry,
      normRel,
      { refresh: true, forceAutoResolve: true }
    );

    const tmdbMatched =
      meta.unmatched !== true &&
      typeof meta["tmdbId"] === "number" &&
      Number.isFinite(Number(meta["tmdbId"])) &&
      Number(meta["tmdbId"]) >= 1;

    if (
      isVideoFile(base) &&
      !isAudioFile(base) &&
      category === "movie" &&
      imvdbAppKeyConfigured() &&
      !tmdbMatched &&
      (fileNameLooksLikeMusicVideo(base) || imvdbMovieRefetchAlways())
    ) {
      const target = libraryPathToTargetEntry(entry, normRel);
      let size: number | null = null;
      try {
        size = (await storage.stat(target)).size;
      } catch {
        size = null;
      }
      const hit = await imvdbSearchVideosFirst(stemForImvdbSearch(base));
      if (hit != null) {
        meta = buildImvdbMetadataRecord(hit, normRel, entry.id, size);
        const mbStem =
          hit.artistNames.length > 0
            ? `${hit.artistNames[0]} - ${hit.songTitle}`
            : stemForImvdbSearch(base);
        try {
          const mb = await resolveMusicFromMusicBrainzSafe(mbStem, normRel);
          if (!mb.unmatched) {
            if (mb.artist) meta.artist = mb.artist;
            if (mb.album) meta.album = mb.album;
            const curPoster =
              typeof meta.posterUrl === "string" ? meta.posterUrl.trim() : "";
            if (!curPoster && mb.posterUrl) {
              meta.posterUrl = mb.posterUrl;
            }
          }
        } catch {
          /* MusicBrainz enrichment is best-effort */
        }
        meta.posterThumb =
          (typeof meta.posterUrl === "string" && meta.posterUrl
            ? meta.posterUrl
            : null) ?? tmdbImageUrl(null);
        const cacheKey = libraryMetadataCacheKey(entry.id, normRel);
        await finalizeLibraryMetadataCacheWrite(
          cacheKey,
          meta,
          entry,
          normRel,
          base
        );
      }
    }
    const sz = meta["size"];
    const fileSize =
      typeof sz === "number" && Number.isFinite(sz) ? sz : undefined;
    const item = catalogItemFromVideoMeta(
      entry.id,
      normRel,
      base,
      category,
      meta,
      fileSize
    );
    updates.push({ root: entry.id, path: normRel, item });
  }
  if (updates.length === 0) return null;
  await yieldCatalogPumpForUserPatch();
  return patchCatalogItemsByPath(updates);
}

/**
 * Force catalog tab `music_video` for these paths (metadata cache + catalog row).
 * IMVDb-backed rows keep their API fields; other files become a local `music_video` stub.
 * By default moves each file to a `Music Videos/` folder beside the library root (same share)
 * so path-based metadata (TMDB vs IMVDb) matches the silo.
 */
export async function pinLibraryPathsAsMusicVideo(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  pathsRaw: string[],
  opts?: { moveToMusicVideosFolder?: boolean }
): Promise<CatalogPayload | null> {
  const norms = [
    ...new Set(pathsRaw.map((p) => normalizeLibraryCatalogRelPath(p)).filter(Boolean)),
  ];
  if (norms.length === 0) return null;
  const updates: Array<{ root: number; path: string; item: CatalogItem }> = [];
  for (const normRel of norms) {
    const baseOrig = path.basename(normRel.replace(/[/\\]/g, "/"));
    if (!isVideoFile(baseOrig)) continue;
    let workRel = normRel;
    if (opts?.moveToMusicVideosFolder !== false) {
      try {
        workRel = await moveVideoIntoMusicVideosSiblingFolder(
          storage,
          entry,
          normRel
        );
      } catch (e) {
        throw new Error(`${normRel}: ${formatUnknownError(e)}`);
      }
    }
    const base = path.basename(workRel.replace(/[/\\]/g, "/"));
    const category = inferCatalogCategory(entry, workRel, base);
    const cacheKey = libraryMetadataCacheKey(entry.id, workRel);
    const existing = await metadataCacheGet<Record<string, unknown>>(cacheKey);
    const target = libraryPathToTargetEntry(entry, workRel);
    let size: number | null = null;
    try {
      size = (await storage.stat(target)).size;
    } catch {
      size = null;
    }
    let title = "";
    if (
      existing != null &&
      typeof existing["title"] === "string" &&
      existing["title"].trim()
    ) {
      title = existing["title"].trim();
    } else {
      title = stemForImvdbSearch(base);
      if (title.length < 2) title = base.replace(/\.[^.]+$/i, "").trim();
    }
    if (title.length < 1) title = base;

    const srcExisting =
      existing != null && typeof existing["source"] === "string"
        ? existing["source"].trim().toLowerCase()
        : "";
    const keepImvdb = srcExisting === "imvdb";

    const posterUrlStr =
      existing != null && typeof existing["posterUrl"] === "string"
        ? existing["posterUrl"].trim()
        : "";

    const next: Record<string, unknown> = {
      ...(existing ?? {}),
      pinnedMusicVideo: true,
      manualPick: true,
      kind: "music_video",
      title,
      smbRoot: entry.id,
      smbPath: workRel,
      size: size ?? existing?.["size"] ?? null,
      posterThumb:
        (posterUrlStr.length > 0 ? posterUrlStr : null) ?? tmdbImageUrl(null),
    };

    if (keepImvdb) {
      next.source = "imvdb";
      next.unmatched = false;
    } else {
      next.source = "local";
      next.unmatched = true;
      delete next.tmdbId;
      delete next.tvdbId;
      delete next.imvdbVideoId;
      if (typeof next.genre !== "string" || !String(next.genre).trim()) {
        next.genre = "Music video";
      }
    }

    await finalizeLibraryMetadataCacheWrite(cacheKey, next, entry, workRel, base);
    const sz = next["size"];
    const fileSize =
      typeof sz === "number" && Number.isFinite(sz) ? sz : undefined;
    updates.push({
      root: entry.id,
      path: workRel,
      item: catalogItemFromVideoMeta(
        entry.id,
        workRel,
        base,
        category,
        next,
        fileSize
      ),
    });
  }
  if (updates.length === 0) return null;
  return patchCatalogItemsByPath(updates);
}

function catalogItemFromParsedMeta(
  entry: LibraryRootEntry,
  normRel: string,
  ctx: ParsedVideoPathContext,
  meta: Record<string, unknown>
): CatalogItem {
  const fileName = path.basename(normRel.replace(/[/\\]/g, "/"));
  const category = inferCatalogCategory(entry, normRel, fileName);
  return catalogItemFromVideoMeta(
    entry.id,
    normRel,
    ctx.base,
    category,
    meta,
    ctx.fileSize ?? undefined
  );
}

export type ApplyMetadataProgress = (
  done: number,
  total: number,
  message?: string
) => void;

/** Optional catalog-derived rows: skip TVDB when [tvdbId] matches the pick and fields exist. */
export type LocalEpisodeHint = {
  path: string;
  tvdbId: string;
  episodeTitle?: string;
  episodeOverview?: string;
  episodeStillUrl?: string;
};

export type ApplyMetadataOptions = {
  onProgress?: ApplyMetadataProgress;
  localEpisodeHints?: LocalEpisodeHint[];
};

export function parseLocalEpisodeHints(raw: unknown): LocalEpisodeHint[] | undefined {
  if (!Array.isArray(raw) || raw.length === 0) return undefined;
  const out: LocalEpisodeHint[] = [];
  for (const row of raw) {
    if (!row || typeof row !== "object" || Array.isArray(row)) continue;
    const o = row as Record<string, unknown>;
    const path = normalizeLibraryCatalogRelPath(
      typeof o.path === "string" ? o.path : ""
    );
    if (!path) continue;
    const tvdbId = String(o.tvdbId ?? "").trim();
    if (!tvdbId) continue;
    const episodeTitle =
      typeof o.episodeTitle === "string" ? o.episodeTitle.trim() : "";
    const episodeOverview =
      typeof o.episodeOverview === "string" ? o.episodeOverview.trim() : "";
    const episodeStillUrl =
      typeof o.episodeStillUrl === "string" ? o.episodeStillUrl.trim() : "";
    if (
      episodeTitle.length === 0 &&
      episodeOverview.length === 0 &&
      episodeStillUrl.length === 0
    ) {
      continue;
    }
    out.push({
      path,
      tvdbId,
      ...(episodeTitle ? { episodeTitle } : {}),
      ...(episodeOverview ? { episodeOverview } : {}),
      ...(episodeStillUrl ? { episodeStillUrl } : {}),
    });
  }
  return out.length > 0 ? out : undefined;
}

/**
 * Parse `pick` from `POST /api/library/smb/metadata/apply` (and apply-async) bodies.
 */
export function parseMetadataPickBody(
  pick: Record<string, unknown>
): { ok: true; pick: MetadataPick } | { ok: false; error: string } {
  const src = String(pick.source ?? "").trim().toLowerCase();
  if (src === "tmdb_movie") {
    const id = Number(pick.tmdbId);
    if (!Number.isFinite(id)) return { ok: false, error: "bad_tmdbId" };
    return { ok: true, pick: { source: "tmdb_movie", tmdbId: Math.floor(id) } };
  }
  if (src === "tmdb_tv") {
    const id = Number(pick.tmdbId);
    if (!Number.isFinite(id)) return { ok: false, error: "bad_tmdbId" };
    return { ok: true, pick: { source: "tmdb_tv", tmdbId: Math.floor(id) } };
  }
  if (src === "tvdb") {
    const id = String(pick.tvdbId ?? "").trim();
    if (!id) return { ok: false, error: "bad_tvdbId" };
    return { ok: true, pick: { source: "tvdb", tvdbId: id } };
  }
  if (src === "imvdb") {
    const id = Number(pick.imvdbVideoId);
    if (!Number.isFinite(id) || id < 1) {
      return { ok: false, error: "bad_imvdbVideoId" };
    }
    return {
      ok: true,
      pick: { source: "imvdb", imvdbVideoId: Math.floor(id) },
    };
  }
  if (src === "musicbrainz_release") {
    const id = String(pick.releaseMbid ?? "").trim();
    if (!/^[0-9a-f-]{36}$/i.test(id)) {
      return { ok: false, error: "bad_releaseMbid" };
    }
    return { ok: true, pick: { source: "musicbrainz_release", releaseMbid: id } };
  }
  if (src === "musicbrainz_artist") {
    const id = String(pick.artistMbid ?? "").trim();
    if (!/^[0-9a-f-]{36}$/i.test(id)) {
      return { ok: false, error: "bad_artistMbid" };
    }
    return { ok: true, pick: { source: "musicbrainz_artist", artistMbid: id } };
  }
  if (src === "musicbrainz") {
    const id = String(pick.recordingMbid ?? "").trim();
    if (!/^[0-9a-f-]{36}$/i.test(id)) {
      return { ok: false, error: "bad_recordingMbid" };
    }
    return { ok: true, pick: { source: "musicbrainz", recordingMbid: id } };
  }
  return { ok: false, error: "bad_pick_source" };
}

function tvdbEpisodeDetailsFromReuseFields(fields: {
  episodeTitle?: string;
  episodeOverview?: string;
  episodeStillUrl?: string;
}): TvdbEpisodeDetails | null {
  const name =
    fields.episodeTitle && fields.episodeTitle.trim()
      ? fields.episodeTitle.trim()
      : null;
  const overview =
    fields.episodeOverview && fields.episodeOverview.trim()
      ? fields.episodeOverview.trim()
      : null;
  const rawStill = fields.episodeStillUrl?.trim() ?? "";
  const image =
    rawStill.startsWith("http://") || rawStill.startsWith("https://")
      ? rawStill
      : null;
  if (!name && !overview && !image) return null;
  return { name, overview, image, aired: null };
}

function tvdbEpisodeDetailsFromCachedTvdbMeta(
  meta: Record<string, unknown>,
  pickTvdbId: string,
  sn: number,
  en: number
): TvdbEpisodeDetails | null {
  if (String(meta.source ?? "") !== "tvdb") return null;
  if (String(meta.tvdbId ?? "").trim() !== pickTvdbId) return null;
  const ms = meta.season;
  const me = meta.episode;
  const snM =
    typeof ms === "number" ? ms : Number(ms);
  const enM =
    typeof me === "number" ? me : Number(me);
  if (
    !Number.isFinite(snM) ||
    !Number.isFinite(enM) ||
    Math.floor(snM) !== sn ||
    Math.floor(enM) !== en
  ) {
    return null;
  }
  return tvdbEpisodeDetailsFromReuseFields({
    episodeTitle:
      typeof meta.episodeTitle === "string" ? meta.episodeTitle : undefined,
    episodeOverview:
      typeof meta.episodeOverview === "string"
        ? meta.episodeOverview
        : undefined,
    episodeStillUrl:
      typeof meta.episodeStillUrl === "string"
        ? meta.episodeStillUrl
        : undefined,
  });
}

function prefillTvdbEpisodeLookupFromClientHints(
  episodeLookup: Map<string, TvdbEpisodeDetails>,
  pickTvdbId: string,
  parsedList: Array<{ rel: string; ctx: ParsedVideoPathContext }>,
  hints: LocalEpisodeHint[] | undefined
): void {
  if (!hints?.length) return;
  const byPath = new Map<string, LocalEpisodeHint>();
  for (const h of hints) {
    byPath.set(normalizeLibraryCatalogRelPath(h.path), h);
  }
  for (const { rel, ctx } of parsedList) {
    if (ctx.hint.kind !== "tv") continue;
    const s = ctx.hint.season;
    const e = ctx.hint.episode;
    if (
      s == null ||
      e == null ||
      !Number.isFinite(Number(s)) ||
      !Number.isFinite(Number(e))
    ) {
      continue;
    }
    const sn = Math.floor(Number(s));
    const en = Math.floor(Number(e));
    const key = tvdbEpisodeLookupKey(sn, en);
    if (episodeLookup.has(key)) continue;
    const h = byPath.get(rel);
    if (!h || h.tvdbId !== pickTvdbId) continue;
    const det = tvdbEpisodeDetailsFromReuseFields(h);
    if (det) episodeLookup.set(key, det);
  }
}

async function prefillTvdbEpisodeLookupFromServerCache(
  episodeLookup: Map<string, TvdbEpisodeDetails>,
  entry: LibraryRootEntry,
  pickTvdbId: string,
  parsedList: Array<{ rel: string; ctx: ParsedVideoPathContext }>
): Promise<void> {
  for (const { rel, ctx } of parsedList) {
    if (ctx.hint.kind !== "tv") continue;
    const s = ctx.hint.season;
    const e = ctx.hint.episode;
    if (
      s == null ||
      e == null ||
      !Number.isFinite(Number(s)) ||
      !Number.isFinite(Number(e))
    ) {
      continue;
    }
    const sn = Math.floor(Number(s));
    const en = Math.floor(Number(e));
    const key = tvdbEpisodeLookupKey(sn, en);
    if (episodeLookup.has(key)) continue;
    const raw = await metadataCacheGet<Record<string, unknown>>(
      libraryMetadataCacheKey(entry.id, rel)
    );
    if (!raw) continue;
    const det = tvdbEpisodeDetailsFromCachedTvdbMeta(raw, pickTvdbId, sn, en);
    if (det) episodeLookup.set(key, det);
  }
}

/**
 * During **bulk** metadata applies, optionally yield the event loop between paths so
 * interactive HTTP (browse, playback) can interleave. Set `SMB_METADATA_APPLY_YIELD_MS`
 * to a small delay in ms (e.g. `10`); `0` or `false` disables. When unset, defaults to **10**
 * ms for bulk applies only.
 */
async function cooperativeMetadataApplyYieldBulk(): Promise<void> {
  const raw = (process.env.SMB_METADATA_APPLY_YIELD_MS ?? "").trim();
  if (raw === "0" || /^false$/i.test(raw)) return;
  const ms = raw === "" ? 10 : Number(raw);
  if (!Number.isFinite(ms) || ms <= 0) return;
  await new Promise((r) => setTimeout(r, Math.min(250, Math.floor(ms))));
}

export async function applyMetadataPickToPaths(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  paths: string[],
  pick: MetadataPick,
  options?: ApplyMetadataOptions
): Promise<CatalogPayload | null> {
  // Clear a prior Stop / catalog cancel only when starting a new top-level user session,
  // not when another Fix metadata job is already in flight.
  if (getMetadataApplyMutationDepth() === 0) {
    resetMetadataApplyCancel();
  }
  beginMetadataApplyMutation();
  try {
    return await applyMetadataPickToPathsImpl(
      storage,
      entry,
      paths,
      pick,
      options
    );
  } finally {
    endMetadataApplyMutation();
  }
}

async function applyMetadataPickToPathsImpl(
  storage: LibraryStoragePool,
  entry: LibraryRootEntry,
  paths: string[],
  pick: MetadataPick,
  options?: ApplyMetadataOptions
): Promise<CatalogPayload | null> {
  const norm = [
    ...new Set(paths.map((p) => normalizeLibraryCatalogRelPath(p)).filter(Boolean)),
  ];
  if (norm.length === 0) {
    throw new Error("paths required");
  }
  throwIfMetadataApplyCancelled();

  if (pick.source === "musicbrainz_release") {
    return await applyMusicbrainzReleasePickToPaths(
      storage,
      entry,
      norm,
      pick.releaseMbid,
      options
    );
  }

  if (pick.source === "musicbrainz_artist") {
    return await applyMusicbrainzArtistPickToPaths(
      storage,
      entry,
      norm,
      pick.artistMbid,
      options
    );
  }

  if (pick.source === "musicbrainz" && norm.length > 1) {
    throw new Error(
      "MusicBrainz metadata apply supports one audio file at a time"
    );
  }

  const onProgress = options?.onProgress;
  /**
   * Monotonic path-count progress for the apply job UI. TVDB bulk used to map episode-detail
   * fetch chunks onto `0..total`, which filled the bar before slow per-file cache writes; we
   * reserve part of the range for fetch and the rest for writes (see `episodeFetchCap`).
   */
  let monotonicDone = 0;
  const report = (done: number, total: number, message?: string) => {
    const clamped = Math.max(0, Math.min(total, Math.floor(done)));
    monotonicDone = Math.max(monotonicDone, clamped);
    try {
      onProgress?.(monotonicDone, total, message);
    } catch {
      /* ignore client callback errors */
    }
  };

  if (norm.length === 1) {
    report(0, 1);
    let item: CatalogItem;
    try {
      item = await applyPickToSinglePath(storage, entry, norm[0]!, pick, {
        deferHeavyHydration: false,
      });
    } catch (e) {
      throw new Error(`${norm[0]}: ${formatUnknownError(e)}`);
    }
    report(1, 1);
    throwIfMetadataApplyCancelled();
    await yieldCatalogPumpForUserPatch();
    return patchCatalogItemsByPath([
      { root: entry.id, path: norm[0]!, item },
    ]);
  }

  const parsedList = await mapPool(norm, SMB_APPLY_PARSE_CONCURRENCY, async (rel) => {
    const ctx = await parseVideoHintForPath(storage, entry, rel);
    if (!ctx) {
      throw new Error(`${rel}: Could not parse video path for metadata`);
    }
    return { rel, ctx };
  });

  const updates: Array<{ root: number; path: string; item: CatalogItem }> = [];
  const total = parsedList.length;
  const isBulkApply = total > 1;
  report(0, total);

  try {
    if (isBulkApply) {
      await cooperativeMetadataApplyYieldBulk();
    }
    if (pick.source === "tmdb_movie") {
      report(0, total, "TMDB: loading movie detail…");
      const [detail, logoUrl] = await Promise.all([
        tmdbMovieDetail(pick.tmdbId),
        tmdbPreferredLogoUrlForMovie(pick.tmdbId),
      ]);
      report(0, total, "Writing file metadata…");
      let done = 0;
      for (const { rel, ctx } of parsedList) {
        if (ctx.hint.kind === "tv") {
          throw new Error(
            `${rel}: This file is treated as TV; pick a TV series candidate`
          );
        }
        const movieBase = movieMetaRecordFromDetail(
          detail,
          pick.tmdbId,
          rel,
          logoUrl
        );
        const meta: Record<string, unknown> = {
          ...movieBase,
          smbRoot: entry.id,
          smbPath: rel,
          posterThumb: movieBase.posterUrl ?? tmdbImageUrl(null),
          size: ctx.fileSize,
        };
        const cacheKey = libraryMetadataCacheKey(entry.id, rel);
        await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, ctx.base, {
          deferHeavyHydration: true,
          storage,
        });
        updates.push({
          root: entry.id,
          path: rel,
          item: catalogItemFromParsedMeta(entry, rel, ctx, meta),
        });
        done++;
        report(done, total);
        if (isBulkApply && done < total) {
          await cooperativeMetadataApplyYieldBulk();
        }
      }
    } else if (pick.source === "tmdb_tv") {
      report(0, total, "TMDB: loading series detail…");
      const [detail, logoUrl] = await Promise.all([
        tmdbTvDetail(pick.tmdbId),
        tmdbPreferredLogoUrlForTv(pick.tmdbId),
      ]);
      const seasonsNeeded = new Set<number>();
      for (const { rel, ctx } of parsedList) {
        if (ctx.hint.kind !== "tv") {
          throw new Error(
            `${rel}: This file is treated as a movie; pick a movie candidate`
          );
        }
        const snRaw = ctx.hint.season;
        if (snRaw != null) {
          const sn = Number(snRaw);
          if (Number.isFinite(sn) && sn >= 0) {
            seasonsNeeded.add(Math.floor(sn));
          }
        }
      }
      const seasonList = [...seasonsNeeded].sort((a, b) => a - b);
      const seasonJsonBySn = new Map<number, any>();
      if (seasonList.length > 0) {
        report(0, total, "TMDB: prefetching season data…");
        const prefetchConc = Math.min(
          TMDB_SEASON_APPLY_PREFETCH_CONCURRENCY,
          seasonList.length
        );
        await mapPool(seasonList, prefetchConc, async (sn) => {
          const snI = Math.floor(sn as number);
          const j = await tmdbTvSeasonDetailCached(pick.tmdbId, snI);
          seasonJsonBySn.set(snI, j);
        });
      }
      report(0, total, "Writing episode metadata…");
      const seasonPosters = tmdbTvSeasonPostersFromDetail(detail);
      const posterBlock =
        seasonPosters.length > 0 ? { seasonPosters } : ({} as Record<string, never>);
      let done = 0;
      for (const { rel, ctx } of parsedList) {
        if (ctx.hint.kind !== "tv") {
          throw new Error(`${rel}: This file is treated as a movie; pick a movie candidate`);
        }
        const hint = ctx.hint;
        const snRaw = hint.season;
        const sn = snRaw != null ? Math.floor(Number(snRaw)) : NaN;
        const seasonJson =
          Number.isFinite(sn) && sn >= 0 ? seasonJsonBySn.get(sn) : undefined;
        const epExtras =
          seasonJson != null
            ? tmdbTvEpisodeFieldsFromSeasonJson(seasonJson, hint)
            : { episodeTitle: hint.episodeTitle ?? null };
        const tvExtras = {
          ...posterBlock,
          episodeTitle: epExtras.episodeTitle,
          ...(epExtras.episodeOverview
            ? { episodeOverview: epExtras.episodeOverview }
            : {}),
          ...(epExtras.episodeStillUrl
            ? { episodeStillUrl: epExtras.episodeStillUrl }
            : {}),
          ...(epExtras.episodeAirDate
            ? { episodeAirDate: epExtras.episodeAirDate }
            : {}),
        };
        let meta: Record<string, unknown> = tvMetaRecordFromDetailAndExtras(
          detail,
          pick.tmdbId,
          hint,
          rel,
          tvExtras,
          logoUrl
        );
        meta = {
          ...meta,
          smbRoot: entry.id,
          smbPath: rel,
          posterThumb: meta.posterUrl ?? tmdbImageUrl(null),
          size: ctx.fileSize,
        };
        const cacheKey = libraryMetadataCacheKey(entry.id, rel);
        await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, ctx.base, {
          deferHeavyHydration: true,
          storage,
        });
        updates.push({
          root: entry.id,
          path: rel,
          item: catalogItemFromParsedMeta(entry, rel, ctx, meta),
        });
        done++;
        report(done, total);
        if (isBulkApply && done < total) {
          await cooperativeMetadataApplyYieldBulk();
        }
      }
    } else if (pick.source === "imvdb") {
      report(0, total, "IMVDb: loading video…");
      const hit = await imvdbVideoById(pick.imvdbVideoId);
      if (!hit) {
        throw new Error("IMVDb video not found for id " + pick.imvdbVideoId);
      }
      report(0, total, "Writing music video metadata…");
      let done = 0;
      for (const { rel, ctx } of parsedList) {
        const cacheKey = libraryMetadataCacheKey(entry.id, rel);
        const prev = await metadataCacheGet<Record<string, unknown>>(cacheKey);
        let meta: Record<string, unknown> = {
          ...buildImvdbMetadataRecord(hit, rel, entry.id, ctx.fileSize),
          manualPick: true,
        };
        if (prev != null && prev["pinnedMusicVideo"] === true) {
          meta = { ...meta, pinnedMusicVideo: true };
        }
        const base = path.basename(rel.replace(/[/\\]/g, "/"));
        const mbStem =
          hit.artistNames.length > 0
            ? `${hit.artistNames[0]} - ${hit.songTitle}`
            : stemForImvdbSearch(base);
        try {
          const mb = await resolveMusicFromMusicBrainzSafe(mbStem, rel);
          if (!mb.unmatched) {
            if (mb.artist) meta.artist = mb.artist;
            if (mb.album) meta.album = mb.album;
            const curPoster =
              typeof meta.posterUrl === "string" ? meta.posterUrl.trim() : "";
            if (!curPoster && mb.posterUrl) {
              meta.posterUrl = mb.posterUrl;
            }
          }
        } catch {
          /* MusicBrainz enrichment is best-effort */
        }
        meta = {
          ...meta,
          posterThumb:
            (typeof meta.posterUrl === "string" && meta.posterUrl
              ? meta.posterUrl
              : null) ?? tmdbImageUrl(null),
        };
        await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, ctx.base, {
          deferHeavyHydration: true,
          storage,
        });
        updates.push({
          root: entry.id,
          path: rel,
          item: catalogItemFromParsedMeta(entry, rel, ctx, meta),
        });
        done++;
        report(done, total);
        if (isBulkApply && done < total) {
          await cooperativeMetadataApplyYieldBulk();
        }
      }
    } else if (pick.source === "tvdb") {
      report(0, total, "TVDB: resolving series…");
      const bundle = await tvdbLoadSeriesExtended(pick.tvdbId);
      if (!bundle) {
        throw new Error("TVDB series not found for id " + pick.tvdbId);
      }
      const tv = bundle.resolved;
      const seasonNums = new Set<number>();
      const episodePairs: { season: number; episode: number }[] = [];
      for (const { ctx } of parsedList) {
        if (ctx.hint.kind !== "tv") continue;
        const s = ctx.hint.season;
        const e = ctx.hint.episode;
        if (s != null && Number.isFinite(Number(s))) {
          seasonNums.add(Math.floor(Number(s)));
        }
        if (
          s != null &&
          e != null &&
          Number.isFinite(Number(s)) &&
          Number.isFinite(Number(e))
        ) {
          episodePairs.push({
            season: Math.floor(Number(s)),
            episode: Math.floor(Number(e)),
          });
        }
      }
      /**
       * One shared `tvdbSeasonPosterUrls` pass for the whole apply job (reuses
       * `extendedJson` — no second `/series/.../extended`). Populates hub season
       * tabs and detail “season posters”; without this, bulk TVDB matches only
       * had series `posterUrl` and every season card looked identical.
       */
      let seasonPostersShared:
        | { season: number; posterUrl: string }[]
        | undefined;
      report(0, total, "TVDB: loading season artwork…");
      const seasonPosterRows = await tvdbSeasonPosterUrls(pick.tvdbId, {
        extendedJson: bundle.raw,
      });
      seasonPostersShared =
        seasonPosterRows.length > 0
          ? seasonPosterRows.map((p) => ({
              season: p.season,
              posterUrl: p.posterUrl,
            }))
          : undefined;
      report(0, total, "TVDB: checking local episode cache…");
      const episodeLookup = new Map<string, TvdbEpisodeDetails>();
      prefillTvdbEpisodeLookupFromClientHints(
        episodeLookup,
        pick.tvdbId,
        parsedList,
        options?.localEpisodeHints
      );
      await prefillTvdbEpisodeLookupFromServerCache(
        episodeLookup,
        entry,
        pick.tvdbId,
        parsedList
      );
      const uniqPairs = new Map<
        string,
        { season: number; episode: number }
      >();
      for (const p of episodePairs) {
        const k = tvdbEpisodeLookupKey(p.season, p.episode);
        if (!uniqPairs.has(k)) uniqPairs.set(k, p);
      }
      const missingPairs: { season: number; episode: number }[] = [];
      for (const [, pair] of uniqPairs) {
        const k = tvdbEpisodeLookupKey(pair.season, pair.episode);
        if (!episodeLookup.has(k)) missingPairs.push(pair);
      }
      /** Bulk: leave the upper portion of `0..total` for per-file writes (slow SMB + cache). */
      const episodeFetchCap =
        isBulkApply && missingPairs.length > 0
          ? Math.max(1, Math.floor(total * 0.35))
          : 0;
      if (missingPairs.length > 0) {
        report(0, total, "TVDB: loading episode details…");
        const fetched = await tvdbBuildEpisodesLookupForPairs(
          pick.tvdbId,
          missingPairs,
          {
            onChunkProgress: (c, t, detail) => {
              const epTotal = Math.max(1, t);
              const fetchDone =
                episodeFetchCap > 0
                  ? Math.floor((c / epTotal) * episodeFetchCap)
                  : 0;
              report(
                fetchDone,
                total,
                detail != null && detail.length > 0
                  ? `TVDB: episode details ${c} / ${t} (${detail})…`
                  : `TVDB: episode details ${c} / ${t}…`
              );
            },
          }
        );
        for (const [k, v] of fetched) episodeLookup.set(k, v);
      }
      const writeBase = monotonicDone;
      report(writeBase, total, "Writing episode metadata…");
      let done = 0;
      for (const { rel, ctx } of parsedList) {
        if (ctx.hint.kind !== "tv") {
          throw new Error(`${rel}: This file is treated as a movie; pick a movie candidate`);
        }
        const tvBase = await tvMetaRecordFromTvdbResolved(
          tv,
          ctx.hint,
          rel,
          seasonPostersShared,
          episodeLookup,
          { allowLiveEpisodeFetch: false }
        );
        const meta: Record<string, unknown> = {
          ...tvBase,
          smbRoot: entry.id,
          smbPath: rel,
          posterThumb: tvBase.posterUrl ?? tmdbImageUrl(null),
          size: ctx.fileSize,
        };
        const cacheKey = libraryMetadataCacheKey(entry.id, rel);
        await finalizeLibraryMetadataCacheWrite(cacheKey, meta, entry, rel, ctx.base, {
          deferHeavyHydration: true,
          storage,
        });
        updates.push({
          root: entry.id,
          path: rel,
          item: catalogItemFromParsedMeta(entry, rel, ctx, meta),
        });
        done++;
        throwIfMetadataApplyCancelled();
        const span = total - writeBase;
        const mapped =
          span <= 0
            ? done
            : writeBase + Math.min(span, Math.ceil((done * span) / total));
        report(mapped, total, "Writing episode metadata…");
        if (isBulkApply && done < total) {
          await cooperativeMetadataApplyYieldBulk();
        }
      }
    } else {
      throw new Error(
        `Unsupported metadata pick for bulk apply: ${(pick as MetadataPick).source}`
      );
    }
  } catch (e) {
    if (e instanceof Error) throw e;
    throw new Error(formatUnknownError(e));
  }

  report(total, total, "Saving catalog…");
  throwIfMetadataApplyCancelled();
  await yieldCatalogPumpForUserPatch();
  return patchCatalogItemsByPath(updates);
}
