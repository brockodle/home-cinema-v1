import { tmdbGet } from "./tmdb-client.js";

export type TranslatableMetadataField =
  | "title"
  | "overview"
  | "tagline"
  | "tvShowTitle"
  | "episodeTitle"
  | "episodeOverview";

export type TmdbEnglishFieldMap = Partial<Record<TranslatableMetadataField, string>>;

type TmdbTranslationRow = {
  iso_639_1?: string;
  iso_3166_1?: string;
  data?: Record<string, unknown>;
};

/** Pick the English (or US) row from TMDB `/translations` payloads. */
export function pickEnglishTranslationRow(
  translations: TmdbTranslationRow[] | undefined | null
): Record<string, unknown> | null {
  if (!Array.isArray(translations) || translations.length === 0) return null;
  let us: Record<string, unknown> | null = null;
  for (const row of translations) {
    const lang = String(row?.iso_639_1 ?? "").trim().toLowerCase();
    const region = String(row?.iso_3166_1 ?? "").trim().toUpperCase();
    const data =
      row?.data && typeof row.data === "object" && !Array.isArray(row.data)
        ? row.data
        : null;
    if (!data) continue;
    if (lang === "en") return data;
    if (region === "US" && !us) us = data;
  }
  return us;
}

function strField(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const t = v.trim();
  return t.length > 0 ? t : null;
}

function differsFromCurrent(candidate: string, current: string | undefined): boolean {
  const cur = (current ?? "").trim();
  if (!cur) return true;
  return candidate.trim() !== cur;
}

/** Map TMDB translation `data` into canonical metadata field names. */
export function mapTmdbEnglishDataToFields(
  data: Record<string, unknown>,
  target: "movie" | "tv_show" | "tv_episode",
  current: Partial<Record<TranslatableMetadataField, string>>
): TmdbEnglishFieldMap {
  const out: TmdbEnglishFieldMap = {};
  if (target === "movie") {
    const title = strField(data.title);
    if (title && differsFromCurrent(title, current.title)) out.title = title;
    const overview = strField(data.overview);
    if (overview && differsFromCurrent(overview, current.overview)) {
      out.overview = overview;
    }
    const tagline = strField(data.tagline);
    if (tagline && differsFromCurrent(tagline, current.tagline)) {
      out.tagline = tagline;
    }
    return out;
  }
  if (target === "tv_show") {
    const showName = strField(data.name ?? data.title);
    if (showName && differsFromCurrent(showName, current.tvShowTitle ?? current.title)) {
      out.tvShowTitle = showName;
      if (differsFromCurrent(showName, current.title)) out.title = showName;
    }
    const overview = strField(data.overview);
    if (overview && differsFromCurrent(overview, current.overview)) {
      out.overview = overview;
    }
    return out;
  }
  const epTitle = strField(data.name ?? data.title);
  if (epTitle && differsFromCurrent(epTitle, current.episodeTitle)) {
    out.episodeTitle = epTitle;
  }
  const epOverview = strField(data.overview);
  if (epOverview && differsFromCurrent(epOverview, current.episodeOverview)) {
    out.episodeOverview = epOverview;
  }
  return out;
}

/** English primary metadata (`language=en-US`) when `/translations` has no en row. */
export async function fetchTmdbEnglishPrimaryMetadata(input: {
  kind: string;
  tmdbId: number;
  seasonNumber?: number;
  episodeNumber?: number;
  current: Partial<Record<TranslatableMetadataField, string>>;
}): Promise<TmdbEnglishFieldMap> {
  const kind = input.kind.trim().toLowerCase();
  const id = Math.floor(input.tmdbId);
  const merged: TmdbEnglishFieldMap = {};
  const langParams = { language: "en-US" };

  if (kind === "movie") {
    const j = await tmdbGet(`/movie/${id}`, langParams);
    if (j && typeof j === "object") {
      Object.assign(
        merged,
        mapTmdbEnglishDataToFields(j as Record<string, unknown>, "movie", input.current)
      );
    }
    return merged;
  }

  if (kind === "tv") {
    const sn = input.seasonNumber;
    const en = input.episodeNumber;
    const hasEpisode =
      sn != null &&
      en != null &&
      Number.isFinite(Number(sn)) &&
      Number.isFinite(Number(en)) &&
      Math.floor(Number(sn)) >= 0 &&
      Math.floor(Number(en)) > 0;

    if (hasEpisode) {
      const season = Math.floor(Number(sn));
      const episode = Math.floor(Number(en));
      const epJson = await tmdbGet(
        `/tv/${id}/season/${season}/episode/${episode}`,
        langParams
      );
      if (epJson && typeof epJson === "object") {
        Object.assign(
          merged,
          mapTmdbEnglishDataToFields(
            epJson as Record<string, unknown>,
            "tv_episode",
            input.current
          )
        );
      }
    }

    const showJson = await tmdbGet(`/tv/${id}`, langParams);
    if (showJson && typeof showJson === "object") {
      Object.assign(
        merged,
        mapTmdbEnglishDataToFields(showJson as Record<string, unknown>, "tv_show", {
          ...input.current,
          ...merged,
        })
      );
    }
    return merged;
  }

  return merged;
}

export async function fetchTmdbEnglishTranslations(input: {
  kind: string;
  tmdbId: number;
  seasonNumber?: number;
  episodeNumber?: number;
  current: Partial<Record<TranslatableMetadataField, string>>;
}): Promise<TmdbEnglishFieldMap> {
  const kind = input.kind.trim().toLowerCase();
  const id = Math.floor(input.tmdbId);
  const merged: TmdbEnglishFieldMap = {};

  if (kind === "movie") {
    const j = await tmdbGet(`/movie/${id}/translations`);
    const data = pickEnglishTranslationRow(j?.translations);
    if (data) Object.assign(merged, mapTmdbEnglishDataToFields(data, "movie", input.current));
    return merged;
  }

  if (kind === "tv") {
    const sn = input.seasonNumber;
    const en = input.episodeNumber;
    const hasEpisode =
      sn != null &&
      en != null &&
      Number.isFinite(Number(sn)) &&
      Number.isFinite(Number(en)) &&
      Math.floor(Number(sn)) >= 0 &&
      Math.floor(Number(en)) > 0;

    if (hasEpisode) {
      const season = Math.floor(Number(sn));
      const episode = Math.floor(Number(en));
      const epJson = await tmdbGet(
        `/tv/${id}/season/${season}/episode/${episode}/translations`
      );
      const epData = pickEnglishTranslationRow(epJson?.translations);
      if (epData) {
        Object.assign(
          merged,
          mapTmdbEnglishDataToFields(epData, "tv_episode", input.current)
        );
      }
    }

    const showJson = await tmdbGet(`/tv/${id}/translations`);
    const showData = pickEnglishTranslationRow(showJson?.translations);
    if (showData) {
      Object.assign(
        merged,
        mapTmdbEnglishDataToFields(showData, "tv_show", {
          ...input.current,
          ...merged,
        })
      );
    }
    return merged;
  }

  return merged;
}
