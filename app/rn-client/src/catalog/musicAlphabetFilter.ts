/** Flutter `music_alphabet_filter.dart` + path grouping keys. */

/** Strip leading English "The " for letter organization (matches server / Flutter). */
function sortTitleKey(raw: string): string {
  const t = raw.trim();
  if (!t) return '';
  if (t.length > 4) {
    const lower = t.toLowerCase();
    if (lower.startsWith('the ')) {
      const rest = t.slice(4).trimStart();
      if (!rest) return t.toLowerCase();
      return rest.toLowerCase();
    }
  }
  return t.toLowerCase();
}

export function musicAlphabetBucket(name: string): string {
  const key = sortTitleKey(name);
  if (!key) return '#';
  const first = key[0]!;
  if (/[A-Za-z]/.test(first)) return first.toUpperCase();
  return '#';
}

export function musicLetterMatchesName(
  displayName: string,
  letterFilter: string | null
): boolean {
  if (letterFilter == null) return true;
  return musicAlphabetBucket(displayName) === letterFilter;
}

export function musicCompositeAlbumKey(
  artistName: string,
  albumName: string
): string {
  return `${artistName.trim()}|${albumName.trim()}`;
}

export function musicCompositeAlbumDisplayTitle(compositeKey: string): string {
  const parts = compositeKey.split('|');
  if (parts.length < 2) return compositeKey;
  const album = parts.slice(1).join('|').trim();
  return album || compositeKey;
}

export function musicCompositeAlbumArtist(compositeKey: string): string {
  const i = compositeKey.indexOf('|');
  if (i < 0) return compositeKey.trim();
  return compositeKey.slice(0, i).trim();
}
