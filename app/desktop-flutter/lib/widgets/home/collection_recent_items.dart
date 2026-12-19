import '../../catalog/music_library_path.dart';
import '../../catalog/tv_show_folder_title.dart';

bool catalogItemHasPoster(Map<String, dynamic> item) {
  final local = '${item['posterLocalKey'] ?? ''}'.trim();
  final remote = '${item['posterUrl'] ?? ''}'.trim();
  return local.isNotEmpty ||
      remote.startsWith('http://') ||
      remote.startsWith('https://');
}

int compareCatalogIngested(Map<String, dynamic> a, Map<String, dynamic> b) {
  final aAt = '${a['ingestedAt'] ?? ''}';
  final bAt = '${b['ingestedAt'] ?? ''}';
  if (aAt.isNotEmpty && bAt.isNotEmpty) {
    return bAt.compareTo(aAt);
  }
  if (aAt.isNotEmpty) return -1;
  if (bAt.isNotEmpty) return 1;
  final aPath = '${a['path'] ?? ''}';
  final bPath = '${b['path'] ?? ''}';
  return bPath.compareTo(aPath);
}

Map<String, dynamic>? _newestIngestedItem(List<Map<String, dynamic>> items) {
  if (items.isEmpty) return null;
  final sorted = [...items]..sort(compareCatalogIngested);
  return sorted.first;
}

Map<String, dynamic>? _bestPosterItem(List<Map<String, dynamic>> items) {
  final withPoster = items.where(catalogItemHasPoster).toList();
  if (withPoster.isEmpty) return null;
  withPoster.sort(compareCatalogIngested);
  return withPoster.first;
}

bool _musicArtistHasPortraitSource(List<Map<String, dynamic>> tracks) {
  if (musicArtistPortraitLocalKeyForTrackGroup(tracks).isNotEmpty) return true;
  return musicArtistMbidForTrackGroup(tracks).isNotEmpty;
}

/// Collage sources for a collection shelf — category-aware grouping.
List<Map<String, dynamic>> recentCollageItemsForCategory(
  Iterable<Map<String, dynamic>> items,
  String category, {
  int limit = 4,
}) {
  switch (category) {
    case 'tv':
      return recentTvShowCollageItems(items, limit: limit);
    case 'music':
      return recentMusicAlbumCollageItems(items, limit: limit);
    default:
      return recentPosterItemsForCategory(items, category, limit: limit);
  }
}

/// Poster-bearing catalog rows for a collection, newest [ingestedAt] first.
List<Map<String, dynamic>> recentPosterItemsForCategory(
  Iterable<Map<String, dynamic>> items,
  String category, {
  int limit = 4,
}) {
  final rows = items
      .where((it) => '${it['category'] ?? ''}' == category)
      .where(catalogItemHasPoster)
      .toList()
    ..sort(compareCatalogIngested);

  if (rows.length <= limit) return rows;
  return rows.sublist(0, limit);
}

/// One poster per distinct TV show, ordered by the show's newest [ingestedAt].
List<Map<String, dynamic>> recentTvShowCollageItems(
  Iterable<Map<String, dynamic>> items, {
  int limit = 4,
}) {
  final byShow = <String, List<Map<String, dynamic>>>{};
  for (final row in items) {
    if ('${row['category'] ?? ''}' != 'tv') continue;
    byShow.putIfAbsent(tvShowGroupingKeyFromItem(row), () => []).add(row);
  }

  final groups = byShow.entries.toList()
    ..sort((a, b) {
      final aNew = _newestIngestedItem(a.value);
      final bNew = _newestIngestedItem(b.value);
      if (aNew == null && bNew == null) return a.key.compareTo(b.key);
      if (aNew == null) return 1;
      if (bNew == null) return -1;
      return compareCatalogIngested(aNew, bNew);
    });

  final out = <Map<String, dynamic>>[];
  for (final group in groups) {
    final rep = _bestPosterItem(group.value);
    if (rep != null) out.add(rep);
    if (out.length >= limit) break;
  }
  return out;
}

/// One album cover per distinct artist+album, newest [ingestedAt] first.
List<Map<String, dynamic>> recentMusicAlbumCollageItems(
  Iterable<Map<String, dynamic>> items, {
  int limit = 4,
}) {
  final byAlbum = <String, List<Map<String, dynamic>>>{};
  for (final row in items) {
    if ('${row['category'] ?? ''}' != 'music') continue;
    final artist = musicArtistKeyFromItem(row);
    final album = musicAlbumNameFromItem(row);
    byAlbum.putIfAbsent('$artist::$album', () => []).add(row);
  }

  final groups = byAlbum.entries.toList()
    ..sort((a, b) {
      final aNew = _newestIngestedItem(a.value);
      final bNew = _newestIngestedItem(b.value);
      if (aNew == null && bNew == null) return a.key.compareTo(b.key);
      if (aNew == null) return 1;
      if (bNew == null) return -1;
      return compareCatalogIngested(aNew, bNew);
    });

  final out = <Map<String, dynamic>>[];
  for (final group in groups) {
    final rep = _bestPosterItem(group.value);
    if (rep != null) out.add(rep);
    if (out.length >= limit) break;
  }
  return out;
}

/// Artist portrait tiles for four distinct folder artists (not track posters).
List<Map<String, dynamic>> recentMusicArtistCollageItems(
  Iterable<Map<String, dynamic>> items, {
  int limit = 4,
}) {
  final byArtist = <String, List<Map<String, dynamic>>>{};
  for (final row in items) {
    if ('${row['category'] ?? ''}' != 'music') continue;
    byArtist.putIfAbsent(musicArtistKeyFromItem(row), () => []).add(row);
  }

  final groups = byArtist.entries.toList()
    ..sort((a, b) {
      final aNew = _newestIngestedItem(a.value);
      final bNew = _newestIngestedItem(b.value);
      if (aNew == null && bNew == null) return a.key.compareTo(b.key);
      if (aNew == null) return 1;
      if (bNew == null) return -1;
      return compareCatalogIngested(aNew, bNew);
    });

  final out = <Map<String, dynamic>>[];
  for (final group in groups) {
    final tracks = group.value;
    if (!_musicArtistHasPortraitSource(tracks)) continue;
    final rep = _newestIngestedItem(tracks) ?? tracks.first;
    out.add({
      ...Map<String, dynamic>.from(rep),
      '_collageMusicArtist': true,
      '_collageTracks': tracks,
    });
    if (out.length >= limit) break;
  }
  return out;
}
