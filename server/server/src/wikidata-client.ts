import {
  isMetadataExternalFetchBlocked,
  MetadataExternalFetchPausedError,
} from "./metadata-external-fetch-gate.js";

const WIKIDATA_API = "https://www.wikidata.org/w/api.php";

export const WIKIDATA_BIO_MAX_CHARS = 500;
export const WIKIPEDIA_BIO_MAX_CHARS = 1200;

function wikidataFetchTimeoutMs(): number {
  const raw = (process.env.WIKIDATA_FETCH_TIMEOUT_MS ?? "10000").trim();
  const n = Number(raw);
  if (Number.isFinite(n) && n >= 3000) return Math.min(60_000, Math.floor(n));
  return 10_000;
}

/** Pick English description from wbgetentities JSON. Exported for tests. */
export function wikidataDescriptionFromEntityJson(
  j: unknown,
  qid: string
): string | null {
  if (!j || typeof j !== "object") return null;
  const entities = (j as { entities?: Record<string, unknown> }).entities;
  if (!entities || typeof entities !== "object") return null;
  const ent = entities[qid.trim().toUpperCase()] ?? entities[qid.trim()];
  if (!ent || typeof ent !== "object") return null;
  const descriptions = (ent as { descriptions?: Record<string, { value?: string }> })
    .descriptions;
  if (!descriptions || typeof descriptions !== "object") return null;
  for (const lang of ["en", "en-gb", "en-ca"]) {
    const d = descriptions[lang];
    const v = typeof d?.value === "string" ? d.value.trim() : "";
    if (v.length > 0) return v;
  }
  for (const d of Object.values(descriptions)) {
    const v = typeof d?.value === "string" ? d.value.trim() : "";
    if (v.length > 0) return v;
  }
  return null;
}

/** English Wikipedia sitelink title from wbgetentities JSON (e.g. `Weird_Al_Yankovic`). */
export function wikidataEnWikiTitleFromEntityJson(
  j: unknown,
  qid: string
): string | null {
  if (!j || typeof j !== "object") return null;
  const entities = (j as { entities?: Record<string, unknown> }).entities;
  if (!entities || typeof entities !== "object") return null;
  const ent = entities[qid.trim().toUpperCase()] ?? entities[qid.trim()];
  if (!ent || typeof ent !== "object") return null;
  const sitelinks = (ent as { sitelinks?: Record<string, { title?: string }> })
    .sitelinks;
  if (!sitelinks || typeof sitelinks !== "object") return null;
  const en = sitelinks.enwiki ?? sitelinks["enwiki"];
  const title = typeof en?.title === "string" ? en.title.trim() : "";
  return title.length > 0 ? title : null;
}

/** Pick Wikipedia REST summary `extract` from JSON. */
export function wikipediaExtractFromSummaryJson(j: unknown): string | null {
  if (!j || typeof j !== "object") return null;
  const extract = (j as { extract?: string }).extract;
  if (typeof extract !== "string") return null;
  const t = extract.replace(/\s+/g, " ").trim();
  return t.length > 0 ? t : null;
}

export function truncateWikidataBio(
  text: string,
  max = WIKIDATA_BIO_MAX_CHARS
): string {
  const t = text.replace(/\s+/g, " ").trim();
  if (t.length <= max) return t;
  const cut = t.slice(0, max);
  const lastSpace = cut.lastIndexOf(" ");
  if (lastSpace > max * 0.6) return `${cut.slice(0, lastSpace).trim()}…`;
  return `${cut.trim()}…`;
}

async function wikidataFetchEntity(
  qid: string,
  props: string
): Promise<unknown | null> {
  const id = qid.trim().toUpperCase();
  if (!/^Q\d+$/.test(id)) return null;
  if (isMetadataExternalFetchBlocked()) {
    throw new MetadataExternalFetchPausedError();
  }
  const u = new URL(WIKIDATA_API);
  u.searchParams.set("action", "wbgetentities");
  u.searchParams.set("ids", id);
  u.searchParams.set("props", props);
  u.searchParams.set("languages", "en");
  u.searchParams.set("format", "json");
  try {
    const r = await fetch(u.toString(), {
      headers: {
        Accept: "application/json",
        "User-Agent": "HomeCinema/1.0 (music artist bios)",
      },
      signal: AbortSignal.timeout(wikidataFetchTimeoutMs()),
    });
    if (!r.ok) return null;
    return await r.json();
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return null;
  }
}

/**
 * Short English artist bio from Wikidata entity id (e.g. Q123).
 */
export async function wikidataArtistShortDescription(
  qid: string
): Promise<string | null> {
  const id = qid.trim().toUpperCase();
  const j = await wikidataFetchEntity(id, "descriptions");
  if (!j) return null;
  const raw = wikidataDescriptionFromEntityJson(j, id);
  if (!raw) return null;
  return truncateWikidataBio(raw);
}

/**
 * Longer English artist bio from Wikipedia via Wikidata sitelink (REST summary extract).
 */
export async function wikipediaArtistBioFromWikidataQid(
  qid: string
): Promise<string | null> {
  const id = qid.trim().toUpperCase();
  const j = await wikidataFetchEntity(id, "sitelinks");
  if (!j) return null;
  const title = wikidataEnWikiTitleFromEntityJson(j, id);
  if (!title) return null;
  const encoded = encodeURIComponent(title.replace(/ /g, "_"));
  try {
    const r = await fetch(
      `https://en.wikipedia.org/api/rest_v1/page/summary/${encoded}`,
      {
        headers: {
          Accept: "application/json",
          "User-Agent": "HomeCinema/1.0 (music artist bios)",
        },
        signal: AbortSignal.timeout(wikidataFetchTimeoutMs()),
      }
    );
    if (!r.ok) return null;
    const summary = await r.json();
    const raw = wikipediaExtractFromSummaryJson(summary);
    if (!raw) return null;
    return truncateWikidataBio(raw, WIKIPEDIA_BIO_MAX_CHARS);
  } catch (e) {
    if (e instanceof MetadataExternalFetchPausedError) throw e;
    return null;
  }
}

/**
 * Prefer Wikipedia career summary; fall back to Wikidata one-line description.
 */
export async function wikidataArtistBio(qid: string): Promise<string | null> {
  const wiki = await wikipediaArtistBioFromWikidataQid(qid);
  if (wiki) return wiki;
  return wikidataArtistShortDescription(qid);
}
