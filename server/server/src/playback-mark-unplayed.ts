import type { LibraryRootEntry } from "./library-config.js";
import type { MediaPathMapEntry } from "./media-paths.js";
import {
  jellyfinProgressPushConfigured,
  markJellyfinUnplayed,
  resolveJellyfinItemIdForCatalogItem,
} from "./jellyfin-watch-sync.js";
import {
  deletePlaybackProgress,
  getPlaybackProgress,
  type PlaybackProgressEntry,
} from "./playback-progress.js";
import type { MarkPlayedItem } from "./playback-mark-played.js";

export type MarkUnplayedBatchResult = {
  ok: true;
  cleared: number;
  /** Items successfully un-marked on Jellyfin. */
  jellyfinSynced: number;
  /** @deprecated Alias of [jellyfinSynced] kept for older Flutter builds during the Plex → Jellyfin transition. */
  plexSynced: number;
};

async function resolveJellyfinItemIdForItem(
  root: number,
  rel: string,
  roots: LibraryRootEntry[],
  jellyfinSyncPathMaps: MediaPathMapEntry[]
): Promise<string | null> {
  return resolveJellyfinItemIdForCatalogItem(root, rel, roots, jellyfinSyncPathMaps);
}

export async function markCatalogItemUnplayed(
  item: MarkPlayedItem,
  roots: LibraryRootEntry[],
  jellyfinSyncPathMaps: MediaPathMapEntry[]
): Promise<{ cleared: boolean; jellyfinSynced: boolean }> {
  const root = Math.floor(Number(item.root));
  const path = String(item.path ?? "").trim();
  if (!Number.isFinite(root) || root < 0 || !path) {
    throw new Error("invalid_mark_unplayed_item");
  }

  const prev: PlaybackProgressEntry | null = await getPlaybackProgress(root, path);
  let jellyfinItemId = (prev?.jellyfinItemId ?? "").trim() || null;
  if (!jellyfinItemId && jellyfinProgressPushConfigured()) {
    jellyfinItemId = await resolveJellyfinItemIdForItem(
      root,
      path,
      roots,
      jellyfinSyncPathMaps
    );
  }

  if (prev) {
    await deletePlaybackProgress(root, path);
  }

  let jellyfinSynced = false;
  if (jellyfinItemId && jellyfinProgressPushConfigured()) {
    try {
      await markJellyfinUnplayed(jellyfinItemId);
      jellyfinSynced = true;
    } catch (e) {
      console.warn(
        "[Home Cinema] Jellyfin mark-unplayed sync failed:",
        e instanceof Error ? e.message : e
      );
    }
  }

  return { cleared: prev != null, jellyfinSynced };
}

export async function markCatalogItemsUnplayed(
  items: MarkPlayedItem[],
  roots: LibraryRootEntry[],
  jellyfinSyncPathMaps: MediaPathMapEntry[]
): Promise<MarkUnplayedBatchResult> {
  let cleared = 0;
  let jellyfinSynced = 0;
  for (const item of items) {
    const row = await markCatalogItemUnplayed(item, roots, jellyfinSyncPathMaps);
    if (row.cleared) cleared++;
    if (row.jellyfinSynced) jellyfinSynced++;
  }
  return { ok: true, cleared, jellyfinSynced, plexSynced: jellyfinSynced };
}
