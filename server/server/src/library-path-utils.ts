/**
 * Normalizes catalog-relative paths. API handlers validate inputs before use.
 */
export function safeRelativeLibraryPath(rel: string): string {
  const segments = rel.split(/[/\\]+/).filter(Boolean);
  for (const s of segments) {
    if (s === ".") throw new Error("Invalid path: .");
  }
  return segments.length ? "/" + segments.join("/") : "";
}

export function posixJoinWithinShare(basePath: string, rel: string): string {
  const b = basePath.replace(/\/+$/, "");
  const r = rel.replace(/^\/+/, "");
  if (!b && !r) return "/";
  if (!b) return "/" + r;
  if (!r) return b.startsWith("/") ? b : "/" + b;
  const joined = (b.startsWith("/") ? b : "/" + b) + "/" + r;
  return joined.replace(/\/+/g, "/");
}
