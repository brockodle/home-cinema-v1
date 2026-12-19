import path from "node:path";
import { safeRelativeLibraryPath } from "./library-path-utils.js";

/** Normalize absolute local base (no trailing slash). */
export function normalizeLocalLibraryBase(p: string): string {
  const abs = path.resolve(p.trim());
  return abs.replace(/[/\\]+$/, "") || abs;
}

function posixJoinWithinBase(basePath: string, rel: string): string {
  const b = basePath.replace(/[/\\]+$/, "");
  const r = rel.replace(/^[/\\]+/, "");
  if (!r) return b;
  return path.join(b, ...r.split(/[/\\]+/).filter(Boolean));
}

function assertResolvedUnderBase(basePath: string, resolvedAbs: string): void {
  const base = path.resolve(basePath);
  const resolved = path.resolve(resolvedAbs);
  if (resolved !== base && !resolved.startsWith(base + path.sep)) {
    throw new Error("Invalid path: resolves outside configured library root");
  }
}

/** Absolute file or directory path for [localBasePath] + catalog-relative [rel]. */
export function localLibraryPathToAbsolute(
  localBasePath: string,
  rel: string
): string {
  const base = normalizeLocalLibraryBase(localBasePath);
  const safe = safeRelativeLibraryPath(rel);
  const suffix = safe.startsWith("/") ? safe.slice(1) : safe;
  const joined = posixJoinWithinBase(base, suffix);
  const resolved = path.resolve(joined);
  assertResolvedUnderBase(base, resolved);
  return resolved;
}
