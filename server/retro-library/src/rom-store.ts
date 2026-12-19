import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import type { RomCatalogFile, RomEntry } from "./rom-types.js";
import { streamThresholdBytes } from "./rom-delivery.js";

const DATA_DIR = process.env.RETRO_LIBRARY_DATA_DIR?.trim() || "/app/data";
const CATALOG_PATH = path.join(DATA_DIR, "catalog.json");

let catalog: RomCatalogFile | null = null;

function emptyCatalog(romRoot: string): RomCatalogFile {
  return {
    version: 1,
    scannedAt: new Date(0).toISOString(),
    romRoot,
    streamThresholdBytes: streamThresholdBytes(),
    entries: {},
  };
}

export async function loadCatalog(romRoot: string): Promise<RomCatalogFile> {
  if (catalog) return catalog;
  try {
    const raw = await readFile(CATALOG_PATH, "utf8");
    catalog = JSON.parse(raw) as RomCatalogFile;
    if (catalog.version !== 1) {
      catalog = emptyCatalog(romRoot);
    }
  } catch {
    catalog = emptyCatalog(romRoot);
  }
  return catalog;
}

export async function saveCatalog(next: RomCatalogFile): Promise<void> {
  await mkdir(DATA_DIR, { recursive: true });
  catalog = next;
  await writeFile(CATALOG_PATH, `${JSON.stringify(next, null, 2)}\n`, "utf8");
}

export function getCatalogSnapshot(): RomCatalogFile | null {
  return catalog;
}

export function listRomEntries(
  entries: Record<string, RomEntry>,
  opts: { platform?: string; q?: string; offset: number; limit: number }
): { roms: RomEntry[]; total: number } {
  let rows = Object.values(entries).filter((e) => e.status === "ready");
  if (opts.platform) {
    const p = opts.platform.toUpperCase();
    rows = rows.filter((e) => e.platform.toUpperCase() === p);
  }
  if (opts.q) {
    const q = opts.q.toLowerCase();
    rows = rows.filter(
      (e) =>
        e.filename.toLowerCase().includes(q) ||
        e.relativePath.toLowerCase().includes(q)
    );
  }
  rows.sort((a, b) => a.filename.localeCompare(b.filename));
  const total = rows.length;
  const roms = rows.slice(opts.offset, opts.offset + opts.limit);
  return { roms, total };
}

export async function getRomById(id: string): Promise<RomEntry | null> {
  const cat = catalog;
  if (!cat) return null;
  return cat.entries[id] ?? null;
}

export async function recordRomLaunch(id: string): Promise<RomEntry | null> {
  const cat = catalog;
  if (!cat) return null;
  const entry = cat.entries[id];
  if (!entry) return null;
  entry.playCount = (entry.playCount ?? 0) + 1;
  entry.lastLaunchedAt = new Date().toISOString();
  await saveCatalog(cat);
  return entry;
}
