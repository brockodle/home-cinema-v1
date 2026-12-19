/** Flutter `music_library_path.dart` — folder-based Music/<Artist>/<Album>/track. */

const AUDIO_EXT = new Set([
  'mp3',
  'flac',
  'm4a',
  'aac',
  'opus',
  'ogg',
  'wav',
  'wma',
]);

function isAudioFile(name: string): boolean {
  const parts = name.split('.');
  if (parts.length < 2) return false;
  return AUDIO_EXT.has(parts[parts.length - 1]!.toLowerCase());
}

function normalizeDirSegment(name: string): string {
  return name.trim().toLowerCase().replace(/\s+/g, ' ');
}

function pathSegmentIsMusicSilo(name: string): boolean {
  const s = normalizeDirSegment(name);
  if (s === 'music' || s === 'music library') return true;
  if (s.startsWith('music(')) return true;
  return false;
}

function prettyFolderName(s: string): string {
  return s.replace(/[._]+/g, ' ').trim();
}

function pathSegments(relPath: string): string[] {
  return relPath
    .replace(/\\/g, '/')
    .split('/')
    .filter((s) => s.length > 0)
    .map((s) => {
      try {
        return decodeURIComponent(s);
      } catch {
        return s;
      }
    });
}

export function parseStandardMusicLayout(relPath: string): {
  pathArtist: string | null;
  pathAlbum: string | null;
} {
  const segs = pathSegments(relPath);
  if (segs.length < 2) return { pathArtist: null, pathAlbum: null };

  let musicIdx = -1;
  for (let i = 0; i < segs.length; i++) {
    if (pathSegmentIsMusicSilo(segs[i]!)) musicIdx = i;
  }
  const tail = musicIdx >= 0 ? segs.slice(musicIdx + 1) : segs;
  const fileSeg = tail[tail.length - 1]!;
  if (!isAudioFile(fileSeg)) return { pathArtist: null, pathAlbum: null };
  if (tail.length < 2) return { pathArtist: null, pathAlbum: null };

  const pathArtist = prettyFolderName(tail[0]!);
  if (!pathArtist) return { pathArtist: null, pathAlbum: null };
  if (tail.length === 2) return { pathArtist, pathAlbum: null };
  const pathAlbum = prettyFolderName(tail[1]!);
  return { pathArtist, pathAlbum: pathAlbum || null };
}

const FEAT_SUFFIX = /\s+(?:feat\.?|ft\.?|featuring)\s+/i;

export function musicArtistGroupingKey(folderArtist: string): string {
  const trimmed = folderArtist.trim();
  if (!trimmed) return 'Unknown artist';
  const match = FEAT_SUFFIX.exec(trimmed);
  if (match && match.index != null) {
    const primary = trimmed.slice(0, match.index).trim();
    if (primary) return primary;
  }
  return trimmed;
}

function musicItemPathCandidates(item: Record<string, unknown>): string[] {
  const out: string[] = [];
  if (typeof item.path === 'string' && item.path.trim()) out.push(item.path.trim());
  if (typeof item.fileName === 'string' && item.fileName.trim()) {
    out.push(item.fileName.trim());
  }
  return out;
}

/** Thin-client artist index stub path (`__artist__/<name>`), not a real file. */
export function musicIsThinArtistIndexStub(
  item: Record<string, unknown>
): boolean {
  const path = String(item.path ?? '')
    .replaceAll('\\', '/')
    .trim();
  return path.startsWith('__artist__/');
}

/** Authoritative artist key — first folder under Music; never ID3 credits.
 * Thin artist-index stubs use `__artist__/<name>` (not an audio path); honor that name.
 */
export function musicArtistKeyFromItem(item: Record<string, unknown>): string {
  for (const rel of musicItemPathCandidates(item)) {
    const layout = parseStandardMusicLayout(rel);
    if (layout.pathArtist?.trim()) {
      return musicArtistGroupingKey(layout.pathArtist.trim());
    }
    const normalized = rel.replaceAll('\\', '/').trim();
    const stubPrefix = '__artist__/';
    if (normalized.startsWith(stubPrefix)) {
      const name = normalized.slice(stubPrefix.length).trim();
      if (name) return musicArtistGroupingKey(name);
    }
  }
  return 'Unknown artist';
}

export function musicAlbumNameFromItem(item: Record<string, unknown>): string {
  for (const rel of musicItemPathCandidates(item)) {
    const layout = parseStandardMusicLayout(rel);
    if (layout.pathAlbum?.trim()) return layout.pathAlbum.trim();
  }
  const album = item.album ?? item.pathAlbum;
  if (typeof album === 'string' && album.trim()) return album.trim();
  return 'Unknown album';
}
