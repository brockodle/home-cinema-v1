import type { LibraryRootEntry } from "./library-config.js";

/** Legacy SMB login warnings are no longer emitted; pass through unchanged. */
export function filterStaleSmbLoginScanWarnings(
  warnings: string[],
  _roots: LibraryRootEntry[]
): string[] {
  return warnings;
}

/** Lines produced by legacy SMB root-path resolution (kept for warning hygiene). */
export function scanWarningLooksLikeSmbRootPathIssue(line: string): boolean {
  const s = line.trim();
  if (!s) return false;
  return (
    s.includes("no folder matching") ||
    s.includes("Using share root for") ||
    (s.includes("SMB path ") && s.includes("→") && s.includes("matched on share"))
  );
}

function scanWarningRootLabelPrefix(line: string): string | null {
  const idx = line.indexOf(": ");
  if (idx < 1) return null;
  return line.slice(0, idx).trim() || null;
}

export function filterOrphanSmbRootPathScanWarnings(
  warnings: string[],
  roots: LibraryRootEntry[]
): string[] {
  const labels = new Set(roots.map((r) => r.label));
  return warnings.filter((w) => {
    if (!scanWarningLooksLikeSmbRootPathIssue(w)) return true;
    const prefix = scanWarningRootLabelPrefix(w);
    if (!prefix) return true;
    return labels.has(prefix);
  });
}

export function mergeScanWarningsAfterRootResolve(
  existing: string[] | undefined,
  fromResolve: string[]
): string[] | undefined {
  const prev = existing ?? [];
  const kept = prev.filter((w) => !scanWarningLooksLikeSmbRootPathIssue(w));
  const merged = [...fromResolve, ...kept];
  const seen = new Set<string>();
  const out: string[] = [];
  for (const w of merged) {
    const t = w.trim();
    if (!t || seen.has(t)) continue;
    seen.add(t);
    out.push(t);
    if (out.length >= 80) break;
  }
  return out.length ? out : undefined;
}

export function scanWarningsArraysEqual(
  a: string[] | undefined,
  b: string[] | undefined
): boolean {
  return JSON.stringify(a ?? []) === JSON.stringify(b ?? []);
}
