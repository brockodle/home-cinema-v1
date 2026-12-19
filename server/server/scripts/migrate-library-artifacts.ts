/**
 * One-time migration: legacy SMB on-disk names → library-* canonical names.
 *
 * - Renames metadata-cache shard keys `smbmeta:v3:` → `librarymeta:v3:`
 * - Rewrites `/api/library/smb/file` → `/api/library/file` inside cache values
 * - Copies `smb-catalog.json` → `library-catalog.json` when the latter is missing
 *
 * From repo root: `npm run migrate:library-artifacts -w server`
 */
import { copyFile, mkdir, readFile, readdir, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { alternateMetadataCacheKey } from "../src/library-catalog-path.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const dataDir = path.join(__dirname, "..", "data");
const shardDir = path.join(dataDir, "metadata-cache.d");

function rewritePosterUrlsDeep(value: unknown): { value: unknown; changed: boolean } {
  if (typeof value === "string") {
    if (!value.includes("/api/library/smb/")) {
      return { value, changed: false };
    }
    return {
      value: value.replaceAll("/api/library/smb/", "/api/library/"),
      changed: true,
    };
  }
  if (Array.isArray(value)) {
    let changed = false;
    const out = value.map((v) => {
      const r = rewritePosterUrlsDeep(v);
      changed ||= r.changed;
      return r.value;
    });
    return { value: out, changed };
  }
  if (value && typeof value === "object") {
    let changed = false;
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      const r = rewritePosterUrlsDeep(v);
      changed ||= r.changed;
      out[k] = r.value;
    }
    return { value: out, changed };
  }
  return { value, changed: false };
}

async function migrateMetadataCacheShards(): Promise<{
  keysRenamed: number;
  urlRewrites: number;
}> {
  let keysRenamed = 0;
  let urlRewrites = 0;
  let shardFiles: string[] = [];
  try {
    shardFiles = (await readdir(shardDir)).filter((f) => f.endsWith(".json"));
  } catch {
    return { keysRenamed, urlRewrites };
  }

  for (const file of shardFiles) {
    const full = path.join(shardDir, file);
    let parsed: { entries?: Record<string, unknown> };
    try {
      parsed = JSON.parse(await readFile(full, "utf8")) as {
        entries?: Record<string, unknown>;
      };
    } catch {
      continue;
    }
    const ents = parsed.entries;
    if (!ents || typeof ents !== "object") continue;

    let fileDirty = false;
    const nextEntries: Record<string, unknown> = { ...ents };

    for (const [key, val] of Object.entries(ents)) {
      let workingKey = key;
      let workingVal = val;

      if (key.startsWith("smbmeta:v3:")) {
        const alt = alternateMetadataCacheKey(key);
        if (alt && alt !== key && !(alt in nextEntries)) {
          delete nextEntries[key];
          workingKey = alt;
          keysRenamed++;
          fileDirty = true;
        }
      }

      const rewritten = rewritePosterUrlsDeep(workingVal);
      if (rewritten.changed) {
        workingVal = rewritten.value;
        urlRewrites++;
        fileDirty = true;
      }
      nextEntries[workingKey] = workingVal;
    }

    if (fileDirty) {
      await writeFile(full, JSON.stringify({ entries: nextEntries }), "utf8");
    }
  }

  return { keysRenamed, urlRewrites };
}

async function migrateCatalogFile(): Promise<boolean> {
  const canonical = path.join(dataDir, "library-catalog.json");
  const legacy = path.join(dataDir, "smb-catalog.json");
  try {
    await readFile(canonical, "utf8");
    return false;
  } catch {
    try {
      await copyFile(legacy, canonical);
      console.log(`[migrate] Copied ${legacy} → ${canonical}`);
      return true;
    } catch {
      return false;
    }
  }
}

async function main(): Promise<void> {
  await mkdir(dataDir, { recursive: true });
  await mkdir(shardDir, { recursive: true });

  const catalogCopied = await migrateCatalogFile();
  const { keysRenamed, urlRewrites } = await migrateMetadataCacheShards();

  console.log(
    `[migrate] Done. catalogCopied=${catalogCopied} keysRenamed=${keysRenamed} urlFieldRewrites=${urlRewrites}`
  );
}

main().catch((e) => {
  console.error("[migrate] failed:", e);
  process.exit(1);
});
