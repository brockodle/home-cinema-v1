import { ensurePosterCached } from "../poster-cache.js";
import { igdbConfigured, igdbPost } from "./igdb-client.js";
import { gamesMetadataGet, gamesMetadataSet, gamesMetadataDelete } from "./games-metadata-cache.js";
import { patchGameMetadataProbe } from "./games-library-store.js";
import type { GameMetadata } from "./games-library-types.js";
import { steamWebLookupName } from "./steam-web-client.js";

export function gameMetadataNeedsPosterHydrate(meta: GameMetadata): boolean {
  if (meta.coverUrl && !meta.posterLocalKey) return true;
  if (meta.heroUrl && !meta.heroLocalKey) return true;
  return false;
}

export async function gameNeedsIgdbEnrichment(
  steamAppId: string
): Promise<boolean> {
  if (!igdbConfigured()) return false;
  const cached = await gamesMetadataGet(steamAppId);
  if (!cached) return true;
  if (cached.source !== "igdb") return true;
  return gameMetadataNeedsPosterHydrate(cached);
}

type IgdbNamed = { name?: string };
type IgdbCover = { image_id?: string };
type IgdbCompany = { company?: IgdbNamed };
type IgdbGame = {
  id?: number;
  name?: string;
  summary?: string;
  first_release_date?: number;
  genres?: IgdbNamed[];
  platforms?: IgdbNamed[];
  involved_companies?: IgdbCompany[];
  cover?: IgdbCover;
  artworks?: IgdbCover[];
};

function igdbImageUrl(imageId: string, size: string): string {
  return `https://images.igdb.com/igdb/image/upload/t_${size}/${imageId}.jpg`;
}

function formatReleaseDate(unixSec?: number): string | null {
  if (!unixSec || !Number.isFinite(unixSec)) return null;
  try {
    return new Date(unixSec * 1000).toISOString().slice(0, 10);
  } catch {
    return null;
  }
}

async function fetchIgdbGameById(gameId: number): Promise<IgdbGame | null> {
  const games = await igdbPost<IgdbGame>(
    "games",
    `fields name, summary, first_release_date, genres.name, platforms.name, involved_companies.company.name, cover.image_id, artworks.image_id; where id = ${Math.floor(gameId)};`
  );
  return games[0] ?? null;
}

async function fetchIgdbGameBySteamAppId(
  steamAppId: string
): Promise<IgdbGame | null> {
  const external = await igdbPost<{ game?: number }>(
    "external_games",
    `fields game; where uid = "${steamAppId}" & external_game_source = 1; limit 1;`
  );
  const gameId = external[0]?.game;
  if (!gameId) return null;
  const games = await igdbPost<IgdbGame>(
    "games",
    `fields name, summary, first_release_date, genres.name, platforms.name, involved_companies.company.name, cover.image_id, artworks.image_id; where id = ${gameId};`
  );
  return games[0] ?? null;
}

export type IgdbGameSearchHit = {
  id: number;
  name: string;
  releaseDate: string | null;
  coverUrl: string | null;
};

/** IGDB text search for Fix metadata picker. */
export async function searchIgdbGames(
  query: string,
  limit = 12
): Promise<IgdbGameSearchHit[]> {
  const q = query.trim().replace(/\\/g, "\\\\").replace(/"/g, '\\"');
  if (!q || !igdbConfigured()) return [];
  const cap = Math.min(Math.max(1, limit), 25);
  const games = await igdbPost<IgdbGame>(
    "games",
    `search "${q}"; fields name, first_release_date, cover.image_id; limit ${cap};`
  );
  const out: IgdbGameSearchHit[] = [];
  for (const game of games) {
    const id = game.id;
    if (id == null || !Number.isFinite(Number(id))) continue;
    const coverId = game.cover?.image_id;
    out.push({
      id: Math.floor(Number(id)),
      name: game.name?.trim() || `Game ${id}`,
      releaseDate: formatReleaseDate(game.first_release_date),
      coverUrl: coverId ? igdbImageUrl(coverId, "cover_small") : null,
    });
  }
  return out;
}

export async function applyGameMetadataFromIgdbId(
  steamAppId: string,
  igdbGameId: number
): Promise<GameMetadata> {
  const game = await fetchIgdbGameById(igdbGameId);
  if (!game) {
    throw new Error(`IGDB game ${igdbGameId} not found`);
  }
  let meta = gameFromIgdb(steamAppId, game);
  meta = {
    ...meta,
    manualPick: true,
    confidence: 1,
    probedAt: new Date().toISOString(),
  };
  meta = await cachePosterKeys(meta);
  await gamesMetadataSet(meta);
  await patchGameMetadataProbe(steamAppId, meta.confidence);
  return meta;
}

async function cachePosterKeys(
  meta: GameMetadata
): Promise<GameMetadata> {
  let posterLocalKey: string | null = null;
  let heroLocalKey: string | null = null;
  if (meta.coverUrl) {
    posterLocalKey = await ensurePosterCached(meta.coverUrl);
  }
  if (meta.heroUrl) {
    heroLocalKey = await ensurePosterCached(meta.heroUrl);
  }
  return { ...meta, posterLocalKey, heroLocalKey };
}

function gameFromIgdb(steamAppId: string, game: IgdbGame): GameMetadata {
  const coverId = game.cover?.image_id;
  const heroId = game.artworks?.[0]?.image_id ?? coverId;
  return {
    steamAppId,
    title: game.name?.trim() || `Steam ${steamAppId}`,
    summary: game.summary ?? null,
    genres: (game.genres ?? []).map((g) => g.name).filter(Boolean) as string[],
    releaseDate: formatReleaseDate(game.first_release_date),
    platforms: (game.platforms ?? [])
      .map((p) => p.name)
      .filter(Boolean) as string[],
    companies: (game.involved_companies ?? [])
      .map((c) => c.company?.name)
      .filter(Boolean) as string[],
    coverUrl: coverId ? igdbImageUrl(coverId, "cover_big") : null,
    heroUrl: heroId ? igdbImageUrl(heroId, "1080p") : null,
    igdbId: game.id ?? null,
    source: "igdb",
    confidence: 0.95,
    probedAt: new Date().toISOString(),
  };
}

export async function enrichGameMetadata(
  steamAppId: string,
  manifestName: string
): Promise<GameMetadata> {
  const now = new Date().toISOString();
  const existing = await gamesMetadataGet(steamAppId);
  if (
    existing?.source === "igdb" &&
    existing.manualPick &&
    !gameMetadataNeedsPosterHydrate(existing)
  ) {
    return existing;
  }
  if (
    existing?.source === "igdb" &&
    gameMetadataNeedsPosterHydrate(existing)
  ) {
    const hydrated = await cachePosterKeys(existing);
    await gamesMetadataSet(hydrated);
    await patchGameMetadataProbe(steamAppId, hydrated.confidence);
    return hydrated;
  }

  if (igdbConfigured()) {
    try {
      const game = await fetchIgdbGameBySteamAppId(steamAppId);
      if (game) {
        let meta = gameFromIgdb(steamAppId, game);
        meta = await cachePosterKeys(meta);
        await gamesMetadataSet(meta);
        await patchGameMetadataProbe(steamAppId, meta.confidence);
        return meta;
      }
    } catch (e) {
      console.warn(
        `[Home Cinema] IGDB fetch ${steamAppId}:`,
        e instanceof Error ? e.message : String(e)
      );
    }
  }

  const steamName = await steamWebLookupName(steamAppId);
  const meta: GameMetadata = {
    steamAppId,
    title: steamName?.trim() || manifestName.trim() || `Steam ${steamAppId}`,
    source: steamName ? "steam_web" : "manifest",
    confidence: steamName ? 0.5 : 0.2,
    probedAt: now,
  };
  await gamesMetadataSet(meta);
  await patchGameMetadataProbe(steamAppId, meta.confidence);
  return meta;
}

export async function enrichAllGamesMetadata(
  entries: { steamAppId: string; name: string }[],
  onProgress?: (done: number, total: number) => void
): Promise<number> {
  let done = 0;
  for (const entry of entries) {
    if (igdbConfigured()) {
      await gamesMetadataDelete(entry.steamAppId);
    }
    await enrichGameMetadata(entry.steamAppId, entry.name);
    done++;
    onProgress?.(done, entries.length);
  }
  return done;
}

export async function enrichGamesMissingMetadata(
  entries: { steamAppId: string; name: string; metadataProbedAt?: string | null }[],
  onProgress?: (done: number, total: number) => void
): Promise<number> {
  let done = 0;
  const pending: typeof entries = [];
  for (const entry of entries) {
    if (await gameNeedsIgdbEnrichment(entry.steamAppId)) {
      pending.push(entry);
    }
  }
  for (const entry of pending) {
    await enrichGameMetadata(entry.steamAppId, entry.name);
    done++;
    onProgress?.(done, pending.length);
  }
  return done;
}

/** Live probe for /api/diag/metadata (no secrets in response). */
export async function igdbProbeSteamApp(
  steamAppId = "730"
): Promise<Record<string, unknown>> {
  if (!igdbConfigured()) {
    return { ok: false, configured: false };
  }
  try {
    const game = await fetchIgdbGameBySteamAppId(steamAppId);
    if (!game) {
      return { ok: false, configured: true, steamAppId, error: "no_igdb_match" };
    }
    return {
      ok: true,
      configured: true,
      steamAppId,
      title: game.name ?? null,
      igdbId: game.id ?? null,
      hasCover: Boolean(game.cover?.image_id),
    };
  } catch (e) {
    return {
      ok: false,
      configured: true,
      error: e instanceof Error ? e.message : String(e),
    };
  }
}
