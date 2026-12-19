/**
 * In-process fan-out when the on-disk Library catalog changes (SSE subscribers).
 * One Node process only; use shared pub/sub if you scale horizontally.
 */
export type CatalogMetaEventPayload = {
  catalogRevision: number;
  generatedAt: string;
  itemCount: number;
  categoryCounts?: Partial<Record<string, number>>;
  musicLocalPassComplete?: boolean;
  musicLibraryScanVersion?: number;
};

const subscribers = new Set<(meta: CatalogMetaEventPayload) => void>();

export function subscribeCatalogMeta(
  cb: (meta: CatalogMetaEventPayload) => void
): () => void {
  subscribers.add(cb);
  return () => {
    subscribers.delete(cb);
  };
}

export function emitCatalogMeta(meta: CatalogMetaEventPayload): void {
  const copy = [...subscribers];
  for (const cb of copy) {
    try {
      cb(meta);
    } catch (e) {
      console.warn("[Home Cinema] catalog event subscriber error:", e);
    }
  }
}
