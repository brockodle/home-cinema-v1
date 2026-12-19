import type { LibraryRootEntry } from "./library-config.js";
import type { MediaPathMapEntry } from "./media-paths.js";
import {
  jellyfinProgressPushConfigured,
  pushJellyfinPlaybackState,
  resolveJellyfinItemIdForCatalogItem,
} from "./jellyfin-watch-sync.js";
import { putPlaybackProgress, type PlaybackProgressEntry } from "./playback-progress.js";

export type MarkPlayedItem = {
  root: number;
  path: string;
  durationSec?: number | null;
};

export type MarkPlayedBatchResult = {
  ok: true;
  marked: number;
  /** Items successfully pushed to Jellyfin. */
  jellyfinSynced: number;
  /** @deprecated Alias of [jellyfinSynced] kept for older Flutter builds during the Plex → Jellyfin transition. */
  plexSynced: number;
  /** Alias for clients that read `plexPushed` on batch responses. */
  plexPushed: number;
  entries: PlaybackProgressEntry[];
};

export async function markCatalogItemPlayed(
  item: MarkPlayedItem,
  roots: LibraryRootEntry[],
  jellyfinSyncPathMaps: MediaPathMapEntry[]
): Promise<{ row: PlaybackProgressEntry; jellyfinPushed: boolean }> {
  const root = Math.floor(Number(item.root));
  const path = String(item.path ?? "").trim();
  if (!Number.isFinite(root) || root < 0 || !path) {
    throw new Error("invalid_mark_played_item");
  }
  const durRaw = item.durationSec;
  const durationSec = durRaw == null ? null : Number(durRaw);
  const resolvedDur =
    durationSec != null && Number.isFinite(durationSec) && durationSec > 0
      ? durationSec
      : null;
  const positionSec = resolvedDur ?? 1;

  let jellyfinItemId: string | null | undefined;
  if (jellyfinProgressPushConfigured()) {
    try {
      jellyfinItemId = await resolveJellyfinItemIdForCatalogItem(
        root,
        path,
        roots,
        jellyfinSyncPathMaps
      );
    } catch (e) {
      console.warn(
        "[Home Cinema] Jellyfin item resolve failed:",
        e instanceof Error ? e.message : e
      );
    }
  }

  const row = await putPlaybackProgress({
    root,
    path,
    positionSec,
    durationSec: resolvedDur,
    completed: true,
    ...(jellyfinItemId != null ? { jellyfinItemId } : {}),
  });

  let jellyfinPushed = false;
  if (jellyfinProgressPushConfigured()) {
    try {
      jellyfinPushed = await pushJellyfinPlaybackState(row);
    } catch (e) {
      console.warn(
        "[Home Cinema] Jellyfin mark-played sync failed:",
        e instanceof Error ? e.message : e
      );
    }
  }

  return { row, jellyfinPushed };
}

export async function markCatalogItemsPlayed(
  items: MarkPlayedItem[],
  roots: LibraryRootEntry[],
  jellyfinSyncPathMaps: MediaPathMapEntry[]
): Promise<MarkPlayedBatchResult> {
  const entries: PlaybackProgressEntry[] = [];
  let jellyfinSynced = 0;
  for (const item of items) {
    const { row, jellyfinPushed } = await markCatalogItemPlayed(
      item,
      roots,
      jellyfinSyncPathMaps
    );
    entries.push(row);
    if (jellyfinPushed) jellyfinSynced++;
  }
  return {
    ok: true,
    marked: entries.length,
    jellyfinSynced,
    plexSynced: jellyfinSynced,
    plexPushed: jellyfinSynced,
    entries,
  };
}
