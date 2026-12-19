import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";
import {
  carryForwardStickyMusicArtistFields,
  type CatalogItem,
} from "./library-catalog.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function catalogItemKey(root: number, relPath: string): string {
  return `${root}:${normalizeLibraryCatalogRelPath(relPath)}`;
}

export type CatalogChangeRemoved = { root: number; path: string };

export type CatalogChangeRecord = {
  revision: number;
  added: CatalogItem[];
  updated: CatalogItem[];
  removed: CatalogChangeRemoved[];
};

type ChangelogFile = {
  version: 1;
  records: CatalogChangeRecord[];
};

export type CatalogChangesResponse =
  | {
      ok: true;
      unchanged: true;
      catalogRevision: number;
      generatedAt: string;
      itemCount: number;
    }
  | {
      ok: true;
      reset: true;
      catalogRevision: number;
      generatedAt: string;
      itemCount: number;
    }
  | {
      ok: true;
      fromRevision: number;
      catalogRevision: number;
      generatedAt: string;
      itemCount: number;
      added: CatalogItem[];
      updated: CatalogItem[];
      removed: CatalogChangeRemoved[];
      scanWarnings?: string[];
    };

function changelogMaxRevisions(): number {
  const raw = (process.env.SMB_CATALOG_CHANGELOG_MAX_REVISIONS ?? "").trim();
  const n = Number(raw);
  if (!Number.isFinite(n) || n < 1) return 64;
  return Math.min(512, Math.floor(n));
}

function changelogFilePath(): string {
  const fromEnv = (process.env.SMB_CATALOG_CHANGELOG_FILE ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv)
      ? fromEnv
      : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "data", "catalog-changelog.json");
}

let journal: ChangelogFile = { version: 1, records: [] };
let journalLoaded = false;
let lastPersistedByKey: Map<string, CatalogItem> | null = null;

async function ensureJournalLoaded(): Promise<void> {
  if (journalLoaded) return;
  journalLoaded = true;
  try {
    const raw = await readFile(changelogFilePath(), "utf8");
    const j = JSON.parse(raw) as ChangelogFile;
    if (j && j.version === 1 && Array.isArray(j.records)) {
      journal = {
        version: 1,
        records: j.records.filter(
          (r) =>
            r &&
            typeof r.revision === "number" &&
            Array.isArray(r.added) &&
            Array.isArray(r.updated) &&
            Array.isArray(r.removed)
        ),
      };
    }
  } catch {
    journal = { version: 1, records: [] };
  }
}

async function persistJournal(): Promise<void> {
  await ensureJournalLoaded();
  const max = changelogMaxRevisions();
  if (journal.records.length > max) {
    journal.records = journal.records.slice(journal.records.length - max);
  }
  const target = changelogFilePath();
  const dir = path.dirname(target);
  await mkdir(dir, { recursive: true });
  const tmp = path.join(
    dir,
    `.${path.basename(target)}.${process.pid}.${Date.now()}.tmp`
  );
  await writeFile(tmp, JSON.stringify(journal), "utf8");
  await rename(tmp, target);
}

function changeFingerprint(it: CatalogItem): string {
  return JSON.stringify({
    category: it.category,
    contentStamp: it.contentStamp ?? null,
    seasonNumber: it.seasonNumber ?? null,
    episodeNumber: it.episodeNumber ?? null,
    posterLocalKey: it.posterLocalKey ?? null,
    posterUrl: it.posterUrl ?? null,
    musicArtistMbid: it.musicArtistMbid ?? null,
    artistPortraitLocalKey: it.artistPortraitLocalKey ?? null,
    ingestedAt: it.ingestedAt ?? null,
    title: it.title ?? null,
    tmdbId: it.tmdbId ?? null,
    tvdbId: (it as { tvdbId?: unknown }).tvdbId ?? null,
    source: it.source ?? null,
    unmatched: it.unmatched ?? null,
  });
}

/** Diff two catalog snapshots for one revision bump. */
export function diffCatalogItems(
  prevItems: CatalogItem[],
  nextItems: CatalogItem[],
  revision: number
): CatalogChangeRecord {
  const prevMap = new Map<string, CatalogItem>();
  for (const it of prevItems) {
    prevMap.set(catalogItemKey(it.root, it.path), it);
  }
  const nextMap = new Map<string, CatalogItem>();
  for (const it of nextItems) {
    nextMap.set(catalogItemKey(it.root, it.path), it);
  }

  const added: CatalogItem[] = [];
  const updated: CatalogItem[] = [];
  const removed: CatalogChangeRemoved[] = [];

  for (const [key, next] of nextMap) {
    const old = prevMap.get(key);
    if (!old) {
      added.push(next);
    } else if (changeFingerprint(old) !== changeFingerprint(next)) {
      updated.push(next);
    }
  }
  for (const [key, old] of prevMap) {
    if (!nextMap.has(key)) {
      removed.push({ root: old.root, path: old.path });
    }
  }

  return { revision, added, updated, removed };
}

/** Seed in-memory previous items after reading catalog from disk (server boot). */
export function primeCatalogChangeBaseline(items: CatalogItem[]): void {
  const m = new Map<string, CatalogItem>();
  for (const it of items) {
    m.set(catalogItemKey(it.root, it.path), it);
  }
  lastPersistedByKey = m;
}

export function getCatalogChangeBaselineSize(): number {
  return lastPersistedByKey?.size ?? 0;
}

/** Record item-level changes and update the in-memory baseline. */
export async function recordCatalogChanges(
  prevItems: CatalogItem[],
  nextItems: CatalogItem[],
  revision: number
): Promise<CatalogChangeRecord | null> {
  const record = diffCatalogItems(prevItems, nextItems, revision);
  if (
    record.added.length === 0 &&
    record.updated.length === 0 &&
    record.removed.length === 0
  ) {
    primeCatalogChangeBaseline(nextItems);
    return null;
  }
  await ensureJournalLoaded();
  journal.records = journal.records.filter((r) => r.revision !== revision);
  journal.records.push(record);
  journal.records.sort((a, b) => a.revision - b.revision);
  await persistJournal();
  primeCatalogChangeBaseline(nextItems);
  return record;
}

/** Previous items for diff: in-memory baseline or caller-supplied disk snapshot. */
export function previousItemsForCatalogPersist(
  diskItems: CatalogItem[] | undefined
): CatalogItem[] {
  if (lastPersistedByKey && lastPersistedByKey.size > 0) {
    return [...lastPersistedByKey.values()];
  }
  return diskItems ?? [];
}

/** Aggregate revision records into a net delta (last write wins per key). */
export function aggregateCatalogChangeRecords(
  records: CatalogChangeRecord[]
): Omit<CatalogChangeRecord, "revision"> {
  const added = new Map<string, CatalogItem>();
  const updated = new Map<string, CatalogItem>();
  const removed = new Map<string, CatalogChangeRemoved>();

  for (const rec of records) {
    for (const r of rec.removed) {
      const k = catalogItemKey(r.root, r.path);
      added.delete(k);
      updated.delete(k);
      removed.set(k, r);
    }
    for (const it of rec.added) {
      const k = catalogItemKey(it.root, it.path);
      removed.delete(k);
      const prev = updated.get(k) ?? added.get(k);
      const merged = carryForwardStickyMusicArtistFields(prev, it);
      if (added.has(k)) {
        added.set(k, merged);
      } else {
        updated.delete(k);
        added.set(k, merged);
      }
    }
    for (const it of rec.updated) {
      const k = catalogItemKey(it.root, it.path);
      removed.delete(k);
      const prev = updated.get(k) ?? added.get(k);
      const merged = carryForwardStickyMusicArtistFields(prev, it);
      if (added.has(k)) {
        added.set(k, carryForwardStickyMusicArtistFields(added.get(k), merged));
      } else {
        updated.set(k, merged);
      }
    }
  }

  return {
    added: [...added.values()],
    updated: [...updated.values()],
    removed: [...removed.values()],
  };
}

export async function buildCatalogChangesResponse(
  sinceRevision: number,
  catalogRevision: number,
  generatedAt: string,
  itemCount: number,
  scanWarnings?: string[]
): Promise<CatalogChangesResponse> {
  if (sinceRevision === catalogRevision) {
    return {
      ok: true,
      unchanged: true,
      catalogRevision,
      generatedAt,
      itemCount,
    };
  }
  if (sinceRevision > catalogRevision) {
    return {
      ok: true,
      reset: true,
      catalogRevision,
      generatedAt,
      itemCount,
    };
  }

  await ensureJournalLoaded();
  const records = journal.records.filter(
    (r) => r.revision > sinceRevision && r.revision <= catalogRevision
  );

  if (records.length === 0) {
    return {
      ok: true,
      reset: true,
      catalogRevision,
      generatedAt,
      itemCount,
    };
  }

  const minRev = Math.min(...records.map((r) => r.revision));
  if (sinceRevision < minRev - 1) {
    return {
      ok: true,
      reset: true,
      catalogRevision,
      generatedAt,
      itemCount,
    };
  }

  const net = aggregateCatalogChangeRecords(records);
  return {
    ok: true,
    fromRevision: sinceRevision,
    catalogRevision,
    generatedAt,
    itemCount,
    added: net.added,
    updated: net.updated,
    removed: net.removed,
    ...(scanWarnings?.length ? { scanWarnings } : {}),
  };
}

/** Test hook: reset in-memory journal state. */
export function resetCatalogChangelogForTests(): void {
  journal = { version: 1, records: [] };
  journalLoaded = true;
  lastPersistedByKey = null;
}

/** Test hook: inject journal records without disk I/O. */
export function patchCatalogChangelogForTests(
  records: CatalogChangeRecord[]
): void {
  journalLoaded = true;
  journal = { version: 1, records: [...records] };
}
