import { createHash } from "node:crypto";
import { readdir, stat } from "node:fs/promises";
import path from "node:path";
import {
  isRomExtension,
  isBiosPath,
  platformFromPath,
  recommendedEmulatorKey,
} from "./platform-map.js";
import type { RomCatalogFile, RomEntry, RomScanSummary } from "./rom-types.js";
import { loadCatalog, saveCatalog } from "./rom-store.js";
import {
  buildRomDeliveryFields,
  streamThresholdBytes,
} from "./rom-delivery.js";

function romId(relativePath: string): string {
  return createHash("sha256").update(relativePath).digest("hex").slice(0, 16);
}

async function walkDir(
  root: string,
  dir: string,
  onFile: (absPath: string, relPath: string, name: string) => Promise<void>
): Promise<void> {
  let entries;
  try {
    entries = await readdir(dir, { withFileTypes: true });
  } catch (e) {
    throw new Error(`readdir ${dir}: ${e instanceof Error ? e.message : String(e)}`);
  }
  for (const ent of entries) {
    const abs = path.join(dir, ent.name);
    const rel = path.relative(root, abs).replace(/\\/g, "/");
    if (ent.isDirectory()) {
      await walkDir(root, abs, onFile);
    } else if (ent.isFile()) {
      await onFile(abs, rel, ent.name);
    }
  }
}

export async function scanRomLibrary(romRoot: string): Promise<{
  catalog: RomCatalogFile;
  summary: RomScanSummary;
}> {
  const previous = await loadCatalog(romRoot);
  const summary: RomScanSummary = {
    platformsFound: [],
    romsFound: 0,
    placeholdersSkipped: 0,
    incompleteSkipped: 0,
    errors: [],
  };
  const platformSet = new Set<string>();
  const entries: Record<string, RomEntry> = {};

  try {
    await walkDir(romRoot, romRoot, async (absPath, relPath, name) => {
      if (isBiosPath(relPath)) return;
      if (name.toLowerCase().endsWith(".part")) {
        summary.incompleteSkipped++;
        return;
      }
      if (!isRomExtension(name)) {
        return;
      }
      let st;
      try {
        st = await stat(absPath);
      } catch (e) {
        summary.errors.push(
          `${relPath}: ${e instanceof Error ? e.message : String(e)}`
        );
        return;
      }
      if (!st.isFile() || st.size <= 0) {
        summary.placeholdersSkipped++;
        return;
      }
      const platform = platformFromPath(relPath, name);
      platformSet.add(platform);
      const id = romId(relPath);
      const prev = previous.entries[id];
      const deliveryFields = buildRomDeliveryFields(id, platform, st.size);
      entries[id] = {
        id,
        platform,
        filename: name,
        relativePath: relPath,
        size: st.size,
        status: "ready",
        emulatorKey: recommendedEmulatorKey(platform),
        ...deliveryFields,
        updatedAt: new Date().toISOString(),
        playCount: prev?.playCount ?? 0,
        lastLaunchedAt: prev?.lastLaunchedAt ?? null,
      };
      summary.romsFound++;
    });
  } catch (e) {
    summary.errors.push(e instanceof Error ? e.message : String(e));
  }

  summary.platformsFound = [...platformSet].sort();
  const catalog: RomCatalogFile = {
    version: 1,
    scannedAt: new Date().toISOString(),
    romRoot,
    streamThresholdBytes: streamThresholdBytes(),
    entries,
  };
  await saveCatalog(catalog);
  return { catalog, summary };
}

export function resolveRomAbsolutePath(
  romRoot: string,
  entry: RomEntry
): string {
  return path.join(romRoot, entry.relativePath);
}
