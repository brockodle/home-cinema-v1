/**
 * Canonical relative path keys for catalog rows, metadata cache, and API `path` params.
 * Walk stores paths like `Movies/foo.mkv` (no leading slash); clients sometimes send `/Movies/...`.
 */
export function normalizeLibraryCatalogRelPath(rel: string): string {
  let s = rel.replace(/\\/g, "/").trim();
  while (s.startsWith("/")) s = s.slice(1);
  s = s.replace(/\/+/g, "/");
  return s;
}

export function libraryMetadataCacheKey(rootId: number, rel: string): string {
  return `librarymeta:v3:${rootId}:${normalizeLibraryCatalogRelPath(rel)}`;
}

/** Legacy on-disk cache prefix (dual-read in [metadataCacheGet]). */
export function legacyLibraryMetadataCacheKey(rootId: number, rel: string): string {
  return `smbmeta:v3:${rootId}:${normalizeLibraryCatalogRelPath(rel)}`;
}

export function alternateMetadataCacheKey(key: string): string | null {
  if (key.startsWith("librarymeta:v3:")) {
    return `smbmeta:v3:${key.slice("librarymeta:v3:".length)}`;
  }
  if (key.startsWith("smbmeta:v3:")) {
    return `librarymeta:v3:${key.slice("smbmeta:v3:".length)}`;
  }
  return null;
}
