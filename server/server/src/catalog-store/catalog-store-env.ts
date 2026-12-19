import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export type CatalogStoreMode = "sqlite" | "json";

export function catalogDbFilePath(): string {
  const fromEnv = (process.env.LIBRARY_CATALOG_DB_FILE ?? "").trim();
  if (fromEnv) {
    return path.isAbsolute(fromEnv)
      ? fromEnv
      : path.join(process.cwd(), fromEnv);
  }
  return path.join(__dirname, "..", "..", "data", "catalog.db");
}

export function libraryCatalogJsonMirrorEnabled(): boolean {
  const raw = (process.env.LIBRARY_CATALOG_JSON_MIRROR ?? "").trim().toLowerCase();
  if (raw === "1" || raw === "true" || raw === "yes") return true;
  if (raw === "0" || raw === "false" || raw === "no") return false;
  // Default: mirror JSON during transition when SQLite is primary.
  return readLibraryCatalogStoreModeSync() === "sqlite";
}

let resolvedMode: CatalogStoreMode | null = null;

/** Resolved once per process. Defaults to SQLite (imports legacy JSON on first boot). */
export async function resolveLibraryCatalogStoreMode(): Promise<CatalogStoreMode> {
  if (resolvedMode) return resolvedMode;
  const fromEnv = (process.env.LIBRARY_CATALOG_STORE ?? "").trim().toLowerCase();
  if (fromEnv === "sqlite" || fromEnv === "json") {
    resolvedMode = fromEnv;
    return resolvedMode;
  }
  resolvedMode = "sqlite";
  return resolvedMode;
}

function readLibraryCatalogStoreModeSync(): CatalogStoreMode {
  const fromEnv = (process.env.LIBRARY_CATALOG_STORE ?? "").trim().toLowerCase();
  if (fromEnv === "sqlite" || fromEnv === "json") return fromEnv;
  return resolvedMode ?? "sqlite";
}

export function isSqliteCatalogStoreEnabled(): boolean {
  return readLibraryCatalogStoreModeSync() === "sqlite";
}

export function setResolvedCatalogStoreMode(mode: CatalogStoreMode): void {
  resolvedMode = mode;
}
