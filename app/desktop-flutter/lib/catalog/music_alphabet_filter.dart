import 'library_sort_title.dart';

/// First-letter bucket for music browse (`#` = non A–Z, `null` = show all).
/// Strips a leading English "The " so e.g. "The Beatles" lands under B.
String musicAlphabetBucket(String name) {
  final key = librarySortTitleKey(name);
  if (key.isEmpty) return '#';
  final first = key[0];
  if (RegExp(r'[A-Za-z]').hasMatch(first)) {
    return first.toUpperCase();
  }
  return '#';
}

/// Whether [displayName] matches [letterFilter] (`null` = All, `#` = non-alpha).
bool musicLetterMatchesName(String displayName, String? letterFilter) {
  if (letterFilter == null) return true;
  return musicAlphabetBucket(displayName) == letterFilter;
}

/// Composite album browse key: artist + album (stable delimiter).
String musicCompositeAlbumKey(String artistName, String albumName) {
  return '${artistName.trim()}|${albumName.trim()}';
}

String musicCompositeAlbumDisplayTitle(String compositeKey) {
  final parts = compositeKey.split('|');
  if (parts.length < 2) return compositeKey;
  final album = parts.sublist(1).join('|').trim();
  return album.isNotEmpty ? album : compositeKey;
}

String musicCompositeAlbumArtist(String compositeKey) {
  final i = compositeKey.indexOf('|');
  if (i < 0) return compositeKey.trim();
  return compositeKey.substring(0, i).trim();
}

bool musicTrackMatchesExtensionFilter(
  Map<String, dynamic> track,
  String? extensionFilter,
) {
  final f = extensionFilter?.trim().toLowerCase();
  if (f == null || f.isEmpty) return true;
  final x = track['fileExtension'];
  if (x is String && x.toLowerCase() == f) return true;
  for (final k in ['path', 'fileName', 'smbPath']) {
    final p = track[k];
    if (p is! String || p.trim().isEmpty) continue;
    final dot = p.trim().lastIndexOf('.');
    if (dot < 0 || dot >= p.length - 1) continue;
    if (p.substring(dot + 1).toLowerCase() == f) return true;
  }
  return false;
}
