import path from "node:path";
import type { LibraryRootEntry } from "./library-config.js";
import {
  catalogItemFromMetadataCache,
  patchCatalogItemsByPath,
  readCatalogPayloadFromDisk,
  yieldCatalogPumpForUserPatch,
  type CatalogItem,
} from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath, libraryMetadataCacheKey } from "./library-catalog-path.js";
import { metadataCacheGet } from "./metadata-cache.js";
import { finalizeLibraryMetadataCacheWrite } from "./library-metadata-resolve.js";
import {
  googleTranslateConfigured,
  metadataMachineTranslateConfigured,
  metadataMachineTranslateProvider,
  machineTranslateTextsToEnglish,
  type MachineTranslateProvider,
} from "./metadata-text-translate.js";
import {
  fetchTmdbEnglishPrimaryMetadata,
  fetchTmdbEnglishTranslations,
  type TranslatableMetadataField,
  type TmdbEnglishFieldMap,
} from "./tmdb-translations.js";

/** Bumped when translate HTTP contract changes (capabilities endpoint). */
export const METADATA_TRANSLATE_API_VERSION = 1;

export const METADATA_TRANSLATE_SCOPES = ["episode", "season", "show"] as const;
export type MetadataTranslateScope = (typeof METADATA_TRANSLATE_SCOPES)[number];

type TranslationPipelineDeps = {
  fetchTmdbEnglishTranslations: typeof fetchTmdbEnglishTranslations;
  fetchTmdbEnglishPrimaryMetadata: typeof fetchTmdbEnglishPrimaryMetadata;
  machineTranslateConfigured: typeof metadataMachineTranslateConfigured;
  machineTranslateTextsToEnglish: typeof machineTranslateTextsToEnglish;
};

const defaultTranslationDeps: TranslationPipelineDeps = {
  fetchTmdbEnglishTranslations,
  fetchTmdbEnglishPrimaryMetadata,
  machineTranslateConfigured: metadataMachineTranslateConfigured,
  machineTranslateTextsToEnglish,
};

let translationDeps: TranslationPipelineDeps = defaultTranslationDeps;

/** Test-only hook to stub TMDB/DeepL during integration tests. */
export function __setTranslationDepsForTests(
  overrides: Partial<TranslationPipelineDeps> | null
): void {
  translationDeps = overrides
    ? { ...defaultTranslationDeps, ...overrides }
    : defaultTranslationDeps;
}

export type MetadataTranslateSource =
  | "tmdb"
  | "google"
  | "deepl"
  | "mixed"
  | "none";

export type MetadataTranslateUpdate = {
  root: number;
  path: string;
  fields: Record<string, string>;
  source: MetadataTranslateSource;
};

export type MetadataTranslateSuccess = {
  ok: true;
  translated: boolean;
  source: MetadataTranslateSource;
  fields: Record<string, string>;
  originalFields: Record<string, string>;
  catalogRevision: number;
  episodesUpdated?: number;
  pathsUpdated?: string[];
  updates?: MetadataTranslateUpdate[];
};

const ORIGINAL_FIELD: Partial<Record<TranslatableMetadataField, string>> = {
  title: "titleOriginal",
  overview: "overviewOriginal",
  tagline: "taglineOriginal",
  episodeTitle: "episodeTitleOriginal",
  episodeOverview: "episodeOverviewOriginal",
};

const SHOW_LEVEL_TV_FIELDS = new Set<TranslatableMetadataField>([
  "tvShowTitle",
  "title",
  "overview",
  "tagline",
]);

const CJK_RE =
  /[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uac00-\ud7af]/g;

export function metadataTranslateCapabilities(): {
  ok: true;
  version: number;
  scopes: MetadataTranslateScope[];
  asyncSupported: true;
  tmdbConfigured: boolean;
  deeplConfigured: boolean;
  googleConfigured: boolean;
  machineTranslateConfigured: boolean;
  machineTranslateProvider: MachineTranslateProvider;
} {
  const tmdbConfigured =
    Boolean((process.env.TMDB_API_KEY ?? "").trim()) ||
    Boolean(
      (
        process.env.TMDB_READ_ACCESS_TOKEN ??
        process.env.TMDB_ACCESS_TOKEN ??
        ""
      ).trim()
    );
  const mtProvider = metadataMachineTranslateProvider();
  return {
    ok: true,
    version: METADATA_TRANSLATE_API_VERSION,
    scopes: [...METADATA_TRANSLATE_SCOPES],
    asyncSupported: true,
    tmdbConfigured,
    deeplConfigured: Boolean((process.env.DEEPL_API_KEY ?? "").trim()),
    googleConfigured: googleTranslateConfigured(),
    machineTranslateConfigured: metadataMachineTranslateConfigured(),
    machineTranslateProvider: mtProvider,
  };
}

/** Heuristic: non-empty text that likely needs English translation. */
export function textLooksNonEnglish(
  text: string,
  originalLanguage?: string | null
): boolean {
  const t = text.trim();
  if (!t) return false;
  const lang = (originalLanguage ?? "").trim().toLowerCase();
  if (lang && lang !== "en" && !lang.startsWith("en-")) return true;
  const cjk = (t.match(CJK_RE) ?? []).length;
  if (cjk >= 2 && cjk / t.length >= 0.15) return true;
  if (cjk >= 1 && t.length <= 12) return true;
  return false;
}

function strMeta(meta: Record<string, unknown>, key: string): string {
  const v = meta[key];
  return typeof v === "string" ? v.trim() : "";
}

function metaLooksLikeTvRecord(meta: Record<string, unknown>): boolean {
  const kind = strMeta(meta, "kind").toLowerCase();
  const category = strMeta(meta, "category").toLowerCase();
  if (kind === "tv" || category === "tv") return true;
  if (strMeta(meta, "source").toLowerCase() === "tvdb") return true;
  const showTitle = strMeta(meta, "tvShowTitle");
  const hasSeason =
    intMeta(meta, "seasonNumber") != null || intMeta(meta, "season") != null;
  const hasEpisode =
    intMeta(meta, "episodeNumber") != null || intMeta(meta, "episode") != null;
  if (showTitle && (hasSeason || hasEpisode)) return true;
  if (showTitle && strMeta(meta, "episodeTitle")) return true;
  return false;
}

function intMeta(meta: Record<string, unknown>, key: string): number | undefined {
  const v = meta[key];
  if (v == null) return undefined;
  const n = Number(v);
  if (!Number.isFinite(n)) return undefined;
  return Math.floor(n);
}

export function translatableFieldsForMeta(
  meta: Record<string, unknown>
): TranslatableMetadataField[] {
  const kind = strMeta(meta, "kind").toLowerCase();
  const category = strMeta(meta, "category").toLowerCase();
  if (kind === "music" || category === "music") return [];
  if (kind === "music_video" || category === "music_video") return [];

  if (kind === "tv" || category === "tv" || metaLooksLikeTvRecord(meta)) {
    const fields: TranslatableMetadataField[] = [
      "episodeTitle",
      "episodeOverview",
    ];
    const epOv = strMeta(meta, "episodeOverview");
    const showOv = strMeta(meta, "overview");
    const originalLang =
      strMeta(meta, "original_language") ||
      strMeta(meta, "originalLanguage") ||
      null;
    if (!epOv) {
      fields.push("overview");
    } else if (
      showOv &&
      showOv.replace(/\s+/g, " ") !== epOv.replace(/\s+/g, " ") &&
      textLooksNonEnglish(showOv, originalLang)
    ) {
      fields.push("overview");
    }
    fields.push("tvShowTitle", "title");
    return fields;
  }

  return ["title", "tagline", "overview"];
}

function currentFieldValues(
  meta: Record<string, unknown>,
  fields: TranslatableMetadataField[]
): Partial<Record<TranslatableMetadataField, string>> {
  const out: Partial<Record<TranslatableMetadataField, string>> = {};
  for (const f of fields) {
    if (f === "tvShowTitle") {
      const v = strMeta(meta, "tvShowTitle") || strMeta(meta, "title");
      if (v) out[f] = v;
      continue;
    }
    const v = strMeta(meta, f);
    if (v) out[f] = v;
  }
  return out;
}

function fieldsNeedingTranslation(
  meta: Record<string, unknown>,
  fields: TranslatableMetadataField[]
): TranslatableMetadataField[] {
  const originalLang =
    strMeta(meta, "original_language") ||
    strMeta(meta, "originalLanguage") ||
    null;
  const out: TranslatableMetadataField[] = [];
  for (const f of fields) {
    let text = "";
    if (f === "tvShowTitle") {
      text = strMeta(meta, "tvShowTitle") || strMeta(meta, "title");
    } else {
      text = strMeta(meta, f);
    }
    if (!text) continue;
    if (textLooksNonEnglish(text, originalLang)) out.push(f);
  }
  return out;
}

function mergeEnglishFields(
  meta: Record<string, unknown>,
  english: TmdbEnglishFieldMap | Record<string, string>
): Record<string, string> {
  const applied: Record<string, string> = {};
  for (const [k, v] of Object.entries(english)) {
    if (typeof v !== "string" || !v.trim()) continue;
    const field = k as TranslatableMetadataField;
    const prev = strMeta(meta, field);
    const next = v.trim();
    if (!next || next === prev) continue;
    const origKey = ORIGINAL_FIELD[field];
    if (origKey && prev && !strMeta(meta, origKey)) {
      meta[origKey] = prev;
    }
    meta[field] = next;
    if (field === "tvShowTitle" && !strMeta(meta, "title")) {
      meta["title"] = next;
    }
    applied[field] = next;
  }
  return applied;
}

function collectOriginalFields(meta: Record<string, unknown>): Record<string, string> {
  const out: Record<string, string> = {};
  for (const orig of Object.values(ORIGINAL_FIELD)) {
    if (!orig) continue;
    const v = strMeta(meta, orig);
    if (v) out[orig] = v;
  }
  return out;
}

function combineSources(
  hadTmdb: boolean,
  hadMachine: boolean,
  machineProvider?: MachineTranslateProvider
): MetadataTranslateSource {
  if (hadTmdb && hadMachine) return "mixed";
  if (hadTmdb) return "tmdb";
  if (hadMachine) {
    if (machineProvider === "google") return "google";
    if (machineProvider === "deepl") return "deepl";
    return "deepl";
  }
  return "none";
}

function aggregateSources(sources: MetadataTranslateSource[]): MetadataTranslateSource {
  const hadTmdb = sources.some((s) => s === "tmdb" || s === "mixed");
  const hadGoogle = sources.some((s) => s === "google" || s === "mixed");
  const hadDeepl = sources.some((s) => s === "deepl" || s === "mixed");
  if (hadTmdb && (hadGoogle || hadDeepl)) return "mixed";
  if (hadTmdb) return "tmdb";
  if (hadGoogle) return "google";
  if (hadDeepl) return "deepl";
  return "none";
}

function episodeSeasonNumber(ep: CatalogItem): number {
  if (ep.seasonNumber != null && Number.isFinite(ep.seasonNumber)) {
    return Math.floor(ep.seasonNumber);
  }
  return -1;
}

/** Resolve a catalog row by normalized path (preferred root, then any root, case-insensitive). */
export function findCatalogRowByPath(
  items: CatalogItem[],
  relPath: string,
  preferredRoot?: number
): CatalogItem | null {
  const want = normalizeLibraryCatalogRelPath(relPath);
  if (!want) return null;

  const exact = (it: CatalogItem) =>
    normalizeLibraryCatalogRelPath(it.path) === want;

  if (preferredRoot != null) {
    const onRoot = items.find((it) => it.root === preferredRoot && exact(it));
    if (onRoot) return onRoot;
  }

  const any = items.find(exact);
  if (any) return any;

  const wantLower = want.toLowerCase();
  const loose = items.filter(
    (it) => normalizeLibraryCatalogRelPath(it.path).toLowerCase() === wantLower
  );
  if (loose.length === 1) return loose[0]!;
  if (preferredRoot != null) {
    const onRootLoose = loose.find((it) => it.root === preferredRoot);
    if (onRootLoose) return onRootLoose;
  }
  return loose[0] ?? null;
}

function basenameLower(p: string): string {
  return path.basename(normalizeLibraryCatalogRelPath(p)).toLowerCase();
}

/** Resolve catalog row by path, TMDB episode identity, or basename on preferred root. */
export function findCatalogRowByEpisodeIdentity(
  items: CatalogItem[],
  opts: {
    preferredRoot?: number;
    path?: string;
    tmdbId?: number;
    seasonNumber?: number;
    episodeNumber?: number;
  }
): CatalogItem | null {
  const relPath = opts.path?.trim();
  if (relPath) {
    const byPath = findCatalogRowByPath(items, relPath, opts.preferredRoot);
    if (byPath) return byPath;
  }

  const tid = opts.tmdbId;
  const sn = opts.seasonNumber;
  const en = opts.episodeNumber;
  if (
    tid != null &&
    tid > 0 &&
    sn != null &&
    en != null &&
    Number.isFinite(Number(sn)) &&
    Number.isFinite(Number(en))
  ) {
    const season = Math.floor(Number(sn));
    const episode = Math.floor(Number(en));
    let matches = items.filter((it) => {
      if (it.tmdbId !== tid) return false;
      const rowSn =
        it.seasonNumber != null && Number.isFinite(it.seasonNumber)
          ? Math.floor(it.seasonNumber)
          : null;
      const rowEn =
        it.episodeNumber != null && Number.isFinite(it.episodeNumber)
          ? Math.floor(it.episodeNumber)
          : null;
      return rowSn === season && rowEn === episode;
    });
    if (opts.preferredRoot != null && matches.length > 0) {
      const onRoot = matches.filter((it) => it.root === opts.preferredRoot);
      if (onRoot.length > 0) matches = onRoot;
    }
    if (matches.length === 1) return matches[0]!;
    if (matches.length > 1 && opts.preferredRoot != null) {
      const onRoot = matches.find((it) => it.root === opts.preferredRoot);
      if (onRoot) return onRoot;
    }
    if (matches.length > 0) return matches[0]!;
  }

  if (relPath) {
    const wantBase = basenameLower(relPath);
    if (wantBase) {
      let loose = items.filter((it) => basenameLower(it.path) === wantBase);
      if (opts.preferredRoot != null && loose.length > 0) {
        const onRoot = loose.filter((it) => it.root === opts.preferredRoot);
        if (onRoot.length > 0) loose = onRoot;
      }
      if (loose.length === 1) return loose[0]!;
    }
  }

  return null;
}

export type CatalogPathNotFoundDetails = {
  error: "path_not_in_catalog";
  path: string;
  root: number;
  catalogRevision: number;
};

export class CatalogPathNotFoundError extends Error {
  readonly details: CatalogPathNotFoundDetails;

  constructor(details: CatalogPathNotFoundDetails) {
    super("path_not_in_catalog");
    this.name = "CatalogPathNotFoundError";
    this.details = details;
  }
}

function normalizeShowTitleKey(raw: string): string {
  return raw
    .trim()
    .toLowerCase()
    .replace(/[:'’_.-]+/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

function catalogItemShowTitleKeys(it: CatalogItem): string[] {
  const keys = new Set<string>();
  for (const raw of [it.tvShowTitle, it.title]) {
    if (typeof raw !== "string" || !raw.trim()) continue;
    keys.add(normalizeShowTitleKey(raw));
  }
  return [...keys];
}

export function findTvShowEpisodesInCatalog(
  items: CatalogItem[],
  opts: {
    preferredRoot?: number;
    tmdbTvId?: number;
    showTitle?: string;
    /** Optional relative path — match episodes under the same show folder. */
    pathPrefix?: string;
  }
): CatalogItem[] {
  const tid = opts.tmdbTvId;
  const showTitleKey = opts.showTitle ? normalizeShowTitleKey(opts.showTitle) : "";
  const pathPrefix = opts.pathPrefix?.replace(/\\/g, "/").replace(/^\/+|\/+$/g, "") ?? "";
  const showFolderPrefix = (() => {
    if (!pathPrefix) return "";
    const parts = pathPrefix.split("/").filter(Boolean);
    // Show/Season N/file.mkv or Show/file.mkv
    if (parts.length >= 2) return `${parts[0]}/`;
    return "";
  })();
  const tvItems = items.filter(
    (it) => it.category === "tv" || it.kind === "tv"
  );

  let matches: CatalogItem[] = [];
  if (tid != null && tid > 0) {
    matches = tvItems.filter((it) => {
      if (it.tmdbId === tid) return true;
      if (showTitleKey) {
        return catalogItemShowTitleKeys(it).includes(showTitleKey);
      }
      return false;
    });
  }
  if (matches.length === 0 && showTitleKey) {
    matches = tvItems.filter((it) =>
      catalogItemShowTitleKeys(it).includes(showTitleKey)
    );
  }
  if (matches.length === 0 && showFolderPrefix) {
    matches = tvItems.filter((it) => {
      const p = (it.path ?? "").replace(/\\/g, "/");
      return p === showFolderPrefix.slice(0, -1) || p.startsWith(showFolderPrefix);
    });
  }
  if (opts.preferredRoot != null && matches.length > 0) {
    const onRoot = matches.filter((it) => it.root === opts.preferredRoot);
    if (onRoot.length > 0) matches = onRoot;
  }
  return sortEpisodes(matches);
}

export function findTvSeasonEpisodesInCatalog(
  items: CatalogItem[],
  opts: {
    preferredRoot?: number;
    tmdbTvId?: number;
    showTitle?: string;
    seasonNumber: number;
  }
): CatalogItem[] {
  const season = Math.floor(opts.seasonNumber);
  const showEps = findTvShowEpisodesInCatalog(items, {
    preferredRoot: opts.preferredRoot,
    tmdbTvId: opts.tmdbTvId,
    showTitle: opts.showTitle,
  });
  return showEps.filter((ep) => episodeSeasonNumber(ep) === season);
}

function sortEpisodes(matches: CatalogItem[]): CatalogItem[] {
  matches.sort((a, b) => {
    const sa = a.seasonNumber ?? 9999;
    const sb = b.seasonNumber ?? 9999;
    if (sa !== sb) return sa - sb;
    const ea = a.episodeNumber ?? 9999;
    const eb = b.episodeNumber ?? 9999;
    if (ea !== eb) return ea - eb;
    return a.path.localeCompare(b.path);
  });
  return matches;
}

function bestShowOverviewFromEpisodes(episodes: CatalogItem[]): string {
  let best = "";
  for (const ep of episodes) {
    const o = `${ep.overview ?? ""}`.trim();
    if (o.length > best.length) best = o;
  }
  return best;
}

function catalogRowToMetaSeed(row: CatalogItem): Record<string, unknown> {
  return {
    kind: row.kind,
    category: row.category,
    title: row.title,
    overview: row.overview,
    tvShowTitle: row.tvShowTitle,
    episodeTitle: row.episodeTitle,
    episodeOverview: row.episodeOverview,
    seasonNumber: row.seasonNumber,
    episodeNumber: row.episodeNumber,
    tmdbId: row.tmdbId,
  };
}

async function cooperativeBatchYield(every: number, index: number): Promise<void> {
  if (every <= 0 || index <= 0 || index % every !== 0) return;
  await new Promise<void>((resolve) => setImmediate(resolve));
}

async function runTranslationPipeline(
  meta: Record<string, unknown>,
  catalogRow: CatalogItem,
  opts?: { skipShowLevelFields?: boolean }
): Promise<{
  appliedFields: Record<string, string>;
  source: MetadataTranslateSource;
  translated: boolean;
}> {
  if (!meta.kind) meta.kind = catalogRow.kind;
  if (!meta.category) meta.category = catalogRow.category;

  let fieldList = translatableFieldsForMeta(meta);
  if (opts?.skipShowLevelFields) {
    fieldList = fieldList.filter((f) => !SHOW_LEVEL_TV_FIELDS.has(f));
  }
  if (fieldList.length === 0) {
    return { appliedFields: {}, source: "none", translated: false };
  }

  const needs = fieldsNeedingTranslation(meta, fieldList);
  if (needs.length === 0) {
    return { appliedFields: {}, source: "none", translated: false };
  }

  const current = currentFieldValues(meta, fieldList);
  let hadTmdb = false;
  let hadMachine = false;
  let machineProvider: MachineTranslateProvider = "none";
  const appliedFields: Record<string, string> = {};

  const tmdbId = intMeta(meta, "tmdbId") ?? catalogRow.tmdbId;
  let metaKind =
    strMeta(meta, "kind").toLowerCase() ||
    strMeta(meta, "category").toLowerCase() ||
    catalogRow.kind;
  if (metaKind !== "movie" && metaKind !== "tv" && metaLooksLikeTvRecord(meta)) {
    metaKind = "tv";
    meta.kind = "tv";
  }

  const tmdbInput = {
    kind: metaKind === "movie" || metaKind === "tv" ? metaKind : "tv",
    tmdbId: tmdbId ?? 0,
    seasonNumber:
      intMeta(meta, "seasonNumber") ??
      intMeta(meta, "season") ??
      (catalogRow.seasonNumber ?? undefined),
    episodeNumber:
      intMeta(meta, "episodeNumber") ??
      intMeta(meta, "episode") ??
      (catalogRow.episodeNumber ?? undefined),
    current,
  };

  if (tmdbId != null && (metaKind === "movie" || metaKind === "tv")) {
    const tmdbKind = metaKind;
    try {
      const tmdbFields = await translationDeps.fetchTmdbEnglishTranslations({
        ...tmdbInput,
        kind: tmdbKind,
        tmdbId,
      });
      const merged = mergeEnglishFields(meta, tmdbFields);
      if (Object.keys(merged).length > 0) hadTmdb = true;
      Object.assign(appliedFields, merged);
    } catch (e) {
      console.warn(
        "[Home Cinema] TMDB translations:",
        e instanceof Error ? e.message : e
      );
    }

    try {
      const primaryFields = await translationDeps.fetchTmdbEnglishPrimaryMetadata({
        ...tmdbInput,
        kind: tmdbKind,
        tmdbId,
        current: { ...current, ...appliedFields },
      });
      const merged = mergeEnglishFields(meta, primaryFields);
      if (Object.keys(merged).length > 0) hadTmdb = true;
      Object.assign(appliedFields, merged);
    } catch (e) {
      console.warn(
        "[Home Cinema] TMDB en-US primary metadata:",
        e instanceof Error ? e.message : e
      );
    }
  }

  const stillNeeds = fieldsNeedingTranslation(meta, fieldList);
  if (stillNeeds.length > 0) {
    if (!translationDeps.machineTranslateConfigured()) {
      if (Object.keys(appliedFields).length > 0) {
        return {
          appliedFields,
          source: "tmdb",
          translated: true,
        };
      }
      throw new Error("machine_translate_not_configured");
    }
    const texts: string[] = [];
    const mapIndex: TranslatableMetadataField[] = [];
    for (const f of stillNeeds) {
      let text = "";
      if (f === "tvShowTitle") {
        text = strMeta(meta, "tvShowTitle") || strMeta(meta, "title");
      } else {
        text = strMeta(meta, f);
      }
      if (!text) continue;
      texts.push(text);
      mapIndex.push(f);
    }
    if (texts.length > 0) {
      const { texts: translated, provider } =
        await translationDeps.machineTranslateTextsToEnglish(texts);
      machineProvider = provider;
      const mtMap: Record<string, string> = {};
      for (let i = 0; i < mapIndex.length; i++) {
        const field = mapIndex[i]!;
        const src = texts[i] ?? "";
        const dst = translated[i] ?? "";
        if (!dst.trim() || dst.trim() === src.trim()) continue;
        mtMap[field] = dst.trim();
      }
      const merged = mergeEnglishFields(meta, mtMap);
      if (Object.keys(merged).length > 0) hadMachine = true;
      Object.assign(appliedFields, merged);
    }
  }

  return {
    appliedFields,
    source: combineSources(hadTmdb, hadMachine, machineProvider),
    translated: Object.keys(appliedFields).length > 0,
  };
}

async function prefetchShowLevelFields(
  entry: LibraryRootEntry,
  representative: CatalogItem,
  episodes: CatalogItem[]
): Promise<Record<string, string>> {
  const repPath = normalizeLibraryCatalogRelPath(representative.path);
  const cacheKey = libraryMetadataCacheKey(representative.root, repPath);
  const cached =
    (await metadataCacheGet<Record<string, unknown>>(cacheKey)) ?? {};
  const meta: Record<string, unknown> = {
    ...catalogRowToMetaSeed(representative),
    overview:
      strMeta(catalogRowToMetaSeed(representative), "overview") ||
      bestShowOverviewFromEpisodes(episodes),
    ...cached,
  };

  const { appliedFields } = await runTranslationPipeline(meta, representative, {
    skipShowLevelFields: false,
  });

  const showFields: Record<string, string> = {};
  for (const [k, v] of Object.entries(appliedFields)) {
    if (SHOW_LEVEL_TV_FIELDS.has(k as TranslatableMetadataField)) {
      showFields[k] = v;
    }
  }
  return showFields;
}

export type TranslateCatalogEpisodesBatchOptions = {
  prefetchedShowFields?: Record<string, string>;
  prefetchShowFields?: boolean;
  onProgress?: (done: number, total: number, message?: string) => void;
  yieldEvery?: number;
};

/** Translate each episode row, persist metadata cache + catalog patches. */
export async function translateCatalogEpisodesBatch(
  entry: LibraryRootEntry,
  episodes: CatalogItem[],
  opts: TranslateCatalogEpisodesBatchOptions = {}
): Promise<MetadataTranslateSuccess> {
  if (episodes.length === 0) {
    throw new Error("show_not_in_catalog");
  }

  const payload = await readCatalogPayloadFromDisk();
  if (!payload) {
    throw new Error("catalog_not_loaded");
  }

  const total = episodes.length;
  const yieldEvery = opts.yieldEvery ?? 3;
  let showFields = opts.prefetchedShowFields ?? {};

  if (
    opts.prefetchShowFields !== false &&
    total > 1 &&
    Object.keys(showFields).length === 0
  ) {
    opts.onProgress?.(0, total, "Fetching show-level English metadata…");
    showFields = await prefetchShowLevelFields(entry, episodes[0]!, episodes);
  }

  if (
    total === 1 &&
    opts.prefetchShowFields !== false &&
    Object.keys(showFields).length === 0
  ) {
    const ep = episodes[0]!;
    const epMeta = catalogRowToMetaSeed(ep);
    const showLevelFields = [...SHOW_LEVEL_TV_FIELDS] as TranslatableMetadataField[];
    const showLevelNeeds = fieldsNeedingTranslation(epMeta, showLevelFields);
    if (showLevelNeeds.length > 0) {
      opts.onProgress?.(0, total, "Fetching show-level English metadata…");
      showFields = await prefetchShowLevelFields(entry, ep, episodes);
    }
  }

  const patches: Array<{ root: number; path: string; item: CatalogItem }> = [];
  const pathsUpdated: string[] = [];
  const updates: MetadataTranslateUpdate[] = [];
  const sources: MetadataTranslateSource[] = [];
  let aggregateFields: Record<string, string> = {};
  let aggregateOriginals: Record<string, string> = {};
  const translationEnAt = new Date().toISOString();
  let anyTranslated = false;

  for (let i = 0; i < episodes.length; i++) {
    const ep = episodes[i]!;
    const epPath = normalizeLibraryCatalogRelPath(ep.path);
    const epCacheKey = libraryMetadataCacheKey(ep.root, epPath);
    const cached =
      (await metadataCacheGet<Record<string, unknown>>(epCacheKey)) ?? {};
    const meta: Record<string, unknown> = {
      ...catalogRowToMetaSeed(ep),
      ...cached,
    };

    for (const [k, v] of Object.entries(showFields)) {
      if (v.trim()) meta[k] = v.trim();
    }

    opts.onProgress?.(
      i,
      total,
      total > 1 ? `Translating episode ${i + 1} of ${total}…` : undefined
    );

    const { appliedFields, source, translated } = await runTranslationPipeline(
      meta,
      ep,
      { skipShowLevelFields: Object.keys(showFields).length > 0 }
    );

    if (translated) {
      anyTranslated = true;
      meta.translationEnAt = translationEnAt;
      meta.translationEnSource = source;
      sources.push(source);

      await finalizeLibraryMetadataCacheWrite(
        epCacheKey,
        meta,
        entry,
        epPath,
        path.basename(epPath.replace(/\\/g, "/")) || epPath,
        { deferHeavyHydration: true }
      );

      patches.push({
        root: ep.root,
        path: epPath,
        item: catalogItemFromMetadataCache(ep.root, epPath, meta),
      });
      pathsUpdated.push(epPath);
      updates.push({ root: ep.root, path: epPath, fields: appliedFields, source });
      if (Object.keys(aggregateFields).length === 0) {
        aggregateFields = { ...appliedFields, ...showFields };
        aggregateOriginals = collectOriginalFields(meta);
      }
    }

    opts.onProgress?.(i + 1, total);
    await cooperativeBatchYield(yieldEvery, i + 1);
  }

  if (!anyTranslated) {
    return {
      ok: true,
      translated: false,
      source: "none",
      fields: {},
      originalFields: {},
      catalogRevision: payload.catalogRevision ?? 0,
    };
  }

  opts.onProgress?.(total, total, "Saving catalog changes…");
  await yieldCatalogPumpForUserPatch();
  const patched = await patchCatalogItemsByPath(patches);
  const rev = patched?.catalogRevision ?? payload.catalogRevision ?? 0;

  return {
    ok: true,
    translated: true,
    source: aggregateSources(sources),
    fields: aggregateFields,
    originalFields: aggregateOriginals,
    catalogRevision: rev,
    episodesUpdated: pathsUpdated.length,
    pathsUpdated,
    updates,
  };
}

export type TranslateTvScopeOptions = {
  path?: string;
  tmdbTvId?: number;
  showTitle?: string;
  seasonNumber?: number;
  episodeNumber?: number;
  onProgress?: (done: number, total: number, message?: string) => void;
};

export async function translateTvScopeToEnglish(
  entry: LibraryRootEntry,
  scope: MetadataTranslateScope,
  opts: TranslateTvScopeOptions = {}
): Promise<MetadataTranslateSuccess> {
  const payload = await readCatalogPayloadFromDisk();
  if (!payload) {
    throw new Error("catalog_not_loaded");
  }

  if (scope === "episode") {
    const normRel = normalizeLibraryCatalogRelPath(opts.path ?? "");
    if (!normRel) throw new Error("path_required");
    const row = findCatalogRowByEpisodeIdentity(payload.items, {
      preferredRoot: entry.id,
      path: normRel,
      tmdbId: opts.tmdbTvId,
      seasonNumber: opts.seasonNumber,
      episodeNumber: opts.episodeNumber,
    });
    if (!row) {
      console.warn(
        `[Home Cinema] path_not_in_catalog root=${entry.id} path=${normRel} rev=${payload.catalogRevision ?? 0}`
      );
      throw new CatalogPathNotFoundError({
        error: "path_not_in_catalog",
        path: normRel,
        root: entry.id,
        catalogRevision: payload.catalogRevision ?? 0,
      });
    }
    return translateCatalogEpisodesBatch(entry, [row], {
      prefetchShowFields: false,
      onProgress: opts.onProgress,
    });
  }

  const tid = opts.tmdbTvId;
  const showTitle = opts.showTitle?.trim();
  if ((tid == null || tid <= 0) && !showTitle) {
    throw new Error("missing_tmdb_tv_id");
  }

  if (scope === "season") {
    if (opts.seasonNumber == null || !Number.isFinite(Number(opts.seasonNumber))) {
      throw new Error("missing_season_number");
    }
    const episodes = findTvSeasonEpisodesInCatalog(payload.items, {
      preferredRoot: entry.id,
      tmdbTvId: tid,
      showTitle,
      seasonNumber: Math.floor(Number(opts.seasonNumber)),
    });
    if (episodes.length === 0) {
      throw new Error("season_not_in_catalog");
    }
    return translateCatalogEpisodesBatch(entry, episodes, {
      onProgress: opts.onProgress,
    });
  }

  if (scope === "show") {
    const episodes = findTvShowEpisodesInCatalog(payload.items, {
      preferredRoot: entry.id,
      tmdbTvId: tid,
      showTitle,
    });
    if (episodes.length === 0) {
      throw new Error("show_not_in_catalog");
    }
    return translateCatalogEpisodesBatch(entry, episodes, {
      onProgress: opts.onProgress,
    });
  }

  throw new Error("bad_scope");
}

/** @deprecated Use [translateTvScopeToEnglish] with scope `episode`. */
export async function translateSmbMetadataToEnglish(
  entry: LibraryRootEntry,
  relPath: string
): Promise<MetadataTranslateSuccess> {
  return translateTvScopeToEnglish(entry, "episode", { path: relPath });
}

/** @deprecated Use [translateTvScopeToEnglish] with scope `show`. */
export async function translateTvShowMetadataToEnglish(
  entry: LibraryRootEntry,
  opts: { tmdbTvId?: number; showTitle?: string }
): Promise<MetadataTranslateSuccess> {
  return translateTvScopeToEnglish(entry, "show", {
    tmdbTvId: opts.tmdbTvId,
    showTitle: opts.showTitle,
  });
}

/** Idle background hook: translate one episode row if it looks non-English. */
export async function translateEpisodeRowIfNeeded(
  entry: LibraryRootEntry,
  row: CatalogItem
): Promise<boolean> {
  if (row.category !== "tv" && row.kind !== "tv") return false;
  const meta = catalogRowToMetaSeed(row);
  const needs = fieldsNeedingTranslation(meta, translatableFieldsForMeta(meta));
  if (needs.length === 0) return false;
  const result = await translateCatalogEpisodesBatch(entry, [row], {
    prefetchShowFields: false,
  });
  return result.translated;
}
