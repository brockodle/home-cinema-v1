import {
  catalogItemKey,
  type CatalogItem,
  type CatalogPayload,
} from "./library-catalog.js";
import { normalizeLibraryCatalogRelPath } from "./library-catalog-path.js";

/** Rows touched by a metadata apply / flush / auto-resolve for client patch merge. */
export function catalogItemsForRootPaths(
  payload: CatalogPayload,
  rootId: number,
  paths: string[]
): CatalogItem[] {
  const want = new Set(
    paths.map((p) => catalogItemKey(rootId, normalizeLibraryCatalogRelPath(p)))
  );
  return payload.items.filter((it) =>
    want.has(catalogItemKey(it.root, it.path))
  );
}

/**
 * Lightweight catalog response for interactive metadata routes — avoids serializing
 * 10k+ row catalogs on every Fix metadata (major NAS CPU + client latency win).
 */
export function catalogApplyPatchJson(
  payload: CatalogPayload,
  updatedItems: CatalogItem[]
): Record<string, unknown> {
  return {
    version: payload.version,
    generatedAt: payload.generatedAt,
    itemCount: payload.itemCount,
    catalogRevision: payload.catalogRevision ?? 0,
    updatedItems,
  };
}
