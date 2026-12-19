import 'catalog_movie_variants.dart';
import 'library_sort_title.dart';
import 'metadata_rematch_dialog.dart';

const movieCollectionUncollectedKey = 'uncollected';

String movieCollectionKeyForId(int? tmdbCollectionId) {
  if (tmdbCollectionId == null || tmdbCollectionId <= 0) {
    return movieCollectionUncollectedKey;
  }
  return '$tmdbCollectionId';
}

/// Stable key for a grouped movie row inside a TMDB collection.
String movieCollectionRowSortKey(Map<String, dynamic> row) {
  final primary = movieVariantsOf(row).first;
  final tid = primary['tmdbId'];
  if (tid is num && tid > 0) return 'tmdb:${tid.toInt()}';
  final path = normalizeCatalogRelPath('${primary['path'] ?? ''}');
  if (path.isNotEmpty) return 'path:$path';
  return 'title:${librarySortTitleKeyForItem(primary)}';
}

int _movieReleaseYear(Map<String, dynamic> gridRow) {
  final w = movieVariantsOf(gridRow).first;
  final y = w['year'];
  if (y is num) return y.toInt();
  final rd = w['releaseDate'];
  if (rd is String && rd.length >= 4) {
    return int.tryParse(rd.substring(0, 4)) ?? 9999;
  }
  return 9999;
}

List<Map<String, dynamic>> defaultMovieCollectionReleaseOrder(
  List<Map<String, dynamic>> rows,
) {
  final copy = List<Map<String, dynamic>>.from(rows);
  copy.sort((a, b) {
    final ya = _movieReleaseYear(a);
    final yb = _movieReleaseYear(b);
    if (ya != yb) return ya.compareTo(yb);
    return compareCatalogItemsByListingTitle(
      movieVariantsOf(a).first,
      movieVariantsOf(b).first,
    );
  });
  return copy;
}

/// Prune stale keys and append new rows (release order) not in [manualKeys].
List<String> movieCollectionOrderKeysForRows(
  List<Map<String, dynamic>> rows,
  List<String> manualKeys,
) {
  final rowKeys = rows.map(movieCollectionRowSortKey).toSet();
  final out = manualKeys.where(rowKeys.contains).toList();
  final known = out.toSet();
  final appended = defaultMovieCollectionReleaseOrder(
    rows.where((r) => !known.contains(movieCollectionRowSortKey(r))).toList(),
  );
  for (final row in appended) {
    out.add(movieCollectionRowSortKey(row));
  }
  return out;
}

List<Map<String, dynamic>> applyMovieCollectionOrder(
  List<Map<String, dynamic>> rows,
  List<String> manualKeys,
) {
  if (manualKeys.isEmpty) return defaultMovieCollectionReleaseOrder(rows);
  final byKey = <String, Map<String, dynamic>>{
    for (final row in rows) movieCollectionRowSortKey(row): row,
  };
  final orderedKeys = movieCollectionOrderKeysForRows(rows, manualKeys);
  return [
    for (final key in orderedKeys)
      if (byKey.containsKey(key)) byKey[key]!,
  ];
}
