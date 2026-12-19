/**
 * Push a capped music browse tree into Android Auto (artists → albums → tracks).
 */

import { NativeModules, Platform } from 'react-native';
import { getHomeCinemaClient } from '../api/homeCinemaClient';
import { resolvePosterUri } from '../catalog/catalogImages';
import { musicArtistKeyFromItem } from '../catalog/musicLibraryPath';

type HomeCinemaMediaNative = {
  updateBrowse?: (json: string) => void;
  updateRecent?: (json: string) => void;
};

function native(): HomeCinemaMediaNative | null {
  if (Platform.OS !== 'android') return null;
  return (NativeModules.HomeCinemaMedia as HomeCinemaMediaNative | undefined) ?? null;
}

function rowTitle(item: Record<string, unknown>): string {
  return String(
    item.title ?? item.name ?? item.pathArtist ?? item.folderName ?? 'Unknown'
  ).trim();
}

let lastBrowseKey = '';
let syncing = false;

/** Build + push Auto browse cache from the music catalog (best-effort). */
export async function syncAndroidAutoBrowseTree(): Promise<void> {
  const mod = native();
  if (!mod?.updateBrowse || syncing) return;
  syncing = true;
  try {
    const client = getHomeCinemaClient();
    const page = await client.libraryCatalogPage({
      category: 'music',
      offset: 0,
      limit: 800,
    });
    const items = Array.isArray(page.items)
      ? (page.items as Record<string, unknown>[])
      : Array.isArray(page.rows)
        ? (page.rows as Record<string, unknown>[])
        : [];

    const artistsMap = new Map<
      string,
      { id: string; title: string; artworkUri: string }
    >();
    const albumsByArtist: Record<
      string,
      { id: string; title: string; artworkUri: string }[]
    > = {};
    const tracksByAlbum: Record<
      string,
      {
        mediaId: string;
        root: number;
        path: string;
        title: string;
        artist: string;
        artworkUri: string;
      }[]
    > = {};

    for (const it of items) {
      const path = typeof it.path === 'string' ? it.path : '';
      if (!path) continue;
      const root = typeof it.root === 'number' ? it.root : 0;
      const artistKey =
        musicArtistKeyFromItem(it) ||
        String(it.pathArtist ?? it.albumArtist ?? 'Unknown').trim();
      if (!artistKey) continue;
      const artistId = encodeURIComponent(artistKey).slice(0, 120);
      const albumTitle = String(it.album ?? it.pathAlbum ?? 'Album').trim() || 'Album';
      const albumId = `${artistId}|${encodeURIComponent(albumTitle).slice(0, 80)}`;
      const title = rowTitle(it);
      const artwork = resolvePosterUri(it) ?? '';

      if (!artistsMap.has(artistId)) {
        artistsMap.set(artistId, {
          id: artistId,
          title: artistKey,
          artworkUri: artwork || '',
        });
      }
      if (!albumsByArtist[artistId]) albumsByArtist[artistId] = [];
      if (!albumsByArtist[artistId].some((a) => a.id === albumId)) {
        if (albumsByArtist[artistId].length < 24) {
          albumsByArtist[artistId].push({
            id: albumId,
            title: albumTitle,
            artworkUri: artwork || '',
          });
        }
      }
      if (!tracksByAlbum[albumId]) tracksByAlbum[albumId] = [];
      if (tracksByAlbum[albumId].length < 40) {
        tracksByAlbum[albumId].push({
          mediaId: `track:${root}:${path}`,
          root,
          path,
          title,
          artist: artistKey,
          artworkUri: artwork || '',
        });
      }
    }

    const artists = [...artistsMap.values()].slice(0, 60);
    const payload = {
      artists,
      albumsByArtist,
      tracksByAlbum,
    };
    const key = `${artists.length}:${Object.keys(albumsByArtist).length}`;
    if (key === lastBrowseKey) return;
    lastBrowseKey = key;
    mod.updateBrowse(JSON.stringify(payload));
  } catch (e) {
    console.warn('[android-auto] browse sync failed', e);
  } finally {
    syncing = false;
  }
}

const recent: Array<Record<string, unknown>> = [];

export function pushAndroidAutoRecentTrack(track: {
  root: number;
  path: string;
  title: string;
  artist?: string;
  posterUri?: string | null;
}): void {
  const mod = native();
  if (!mod?.updateRecent) return;
  const mediaId = `track:${track.root}:${track.path}`;
  const entry = {
    mediaId,
    root: track.root,
    path: track.path,
    title: track.title,
    artist: track.artist ?? '',
    artworkUri: track.posterUri ?? '',
  };
  const filtered = recent.filter((r) => r.mediaId !== mediaId);
  filtered.unshift(entry);
  recent.length = 0;
  recent.push(...filtered.slice(0, 30));
  try {
    mod.updateRecent(JSON.stringify(recent));
  } catch {
    /* ignore */
  }
}
