/**
 * In-memory poster URL cache. Native disk cache can layer FileSystem later.
 */
const memory = new Map<string, string>();

export function cachePosterUri(localKey: string, uri: string): void {
  memory.set(localKey.trim(), uri);
}

export function getCachedPosterUri(localKey: string): string | null {
  return memory.get(localKey.trim()) ?? null;
}

export function clearPosterCache(): void {
  memory.clear();
}
