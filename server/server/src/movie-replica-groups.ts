import { createHash } from "node:crypto";
import type { CatalogItem } from "./library-catalog.js";

export type CatalogReplicaPeer = {
  root: number;
  path: string;
  fileName: string;
};

function normFileName(fileName: string): string {
  return fileName.trim().toLowerCase().replace(/\s+/g, " ");
}

/** Stable key for cross-root exact filename replicas. */
export function replicaKeyForFileName(fileName: string): string | null {
  const n = normFileName(fileName);
  if (!n) return null;
  return createHash("sha256").update(`replica:${n}`).digest("hex").slice(0, 16);
}

function isMovieLike(it: CatalogItem): boolean {
  const c = `${it.category ?? ""}`.toLowerCase();
  const k = `${it.kind ?? ""}`.toLowerCase();
  return c === "movie" || k === "movie";
}

/**
 * Annotate movie rows that share the same fileName across 2+ library roots.
 */
export function applyReplicaFields(items: CatalogItem[]): CatalogItem[] {
  const byKey = new Map<string, CatalogItem[]>();
  for (const it of items) {
    if (!isMovieLike(it)) continue;
    const rk = replicaKeyForFileName(it.fileName);
    if (!rk) continue;
    const list = byKey.get(rk) ?? [];
    list.push(it);
    byKey.set(rk, list);
  }

  const peerMap = new Map<string, CatalogReplicaPeer[]>();
  for (const [rk, group] of byKey) {
    const roots = new Set(group.map((g) => g.root));
    if (group.length < 2 || roots.size < 2) continue;
    const peers: CatalogReplicaPeer[] = group.map((g) => ({
      root: g.root,
      path: g.path,
      fileName: g.fileName,
    }));
    peerMap.set(rk, peers);
  }

  if (peerMap.size === 0) return items;

  return items.map((it) => {
    if (!isMovieLike(it)) return it;
    const rk = replicaKeyForFileName(it.fileName);
    if (!rk) return it;
    const peers = peerMap.get(rk);
    if (!peers) return it;
    return {
      ...it,
      replicaKey: rk,
      replicaPeerCount: peers.length,
      crossRootReplica: true,
      replicaPeers: peers.filter(
        (p) => !(p.root === it.root && p.path === it.path)
      ),
    };
  });
}
