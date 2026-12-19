/**
 * Restore `server/data/library-catalog.json` from sharded metadata cache after a bad
 * reconcile or empty catalog. Does not re-scan library storage.
 *
 * From repo root: `npm run catalog:restore-from-cache -w server`
 * Or: `cd server && npm run catalog:restore-from-cache`
 */
import { copyFile, mkdir } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import "../src/env-bootstrap.js";
import { rebuildCatalogFromMetadataCache } from "../src/library-catalog.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const dataDir = path.join(__dirname, "..", "data");
const catalogPath = path.join(dataDir, "library-catalog.json");
const legacyCatalogPath = path.join(dataDir, "smb-catalog.json");
const backupPath = path.join(
  dataDir,
  `library-catalog.json.bak-${Date.now()}`
);

async function main(): Promise<void> {
  await mkdir(dataDir, { recursive: true });
  for (const src of [catalogPath, legacyCatalogPath]) {
    try {
      await copyFile(src, backupPath);
      console.log(`[catalog:restore] Backed up ${src} → ${backupPath}`);
      break;
    } catch {
      /* try next */
    }
  }

  const payload = await rebuildCatalogFromMetadataCache();
  console.log(
    `[catalog:restore] Done. itemCount=${payload.itemCount} revision=${payload.catalogRevision}`
  );
  console.log(
    "[catalog:restore] Restart npm run dev and refresh the desktop app (or delete its local library_catalog_*.json cache)."
  );
}

main().catch((e) => {
  console.error("[catalog:restore] failed:", e);
  process.exit(1);
});
