/// Helpers for in-place binge episode handoff (meta + identity keys).

/// Build playback metadata from a catalog row for optimistic UI during handoff.
Map<String, dynamic> metaFromCatalogRow(
  Map<String, dynamic>? row,
  String relativePath,
  int rootId,
) {
  if (row != null && row.isNotEmpty) {
    final meta = Map<String, dynamic>.from(row);
    meta['root'] ??= rootId;
    meta['path'] ??= relativePath;
    final fn = meta['fileName'];
    if (fn is! String || fn.trim().isEmpty) {
      final parts = relativePath.replaceAll(r'\', '/').split('/');
      meta['fileName'] = parts.isNotEmpty ? parts.last : relativePath;
    }
    return meta;
  }
  final norm = relativePath.replaceAll(r'\', '/');
  final parts = norm.split('/').where((p) => p.isNotEmpty);
  final base = parts.isNotEmpty ? parts.last : norm;
  return {
    'root': rootId,
    'path': relativePath,
    'title': base,
    'fileName': base,
    'kind': 'tv',
    'category': 'tv',
  };
}

/// Stable key for [AnimatedSwitcher] / detail panel identity.
String episodeIdentityKey(Map<String, dynamic>? meta, String relativePath) {
  final path = '${meta?['path'] ?? relativePath}'.replaceAll(r'\', '/');
  if (path.isNotEmpty) return path;
  final sn = meta?['seasonNumber'] ?? meta?['season'];
  final en = meta?['episodeNumber'] ?? meta?['episode'];
  if (sn != null && en != null) return 'S${sn}E$en';
  return relativePath;
}
