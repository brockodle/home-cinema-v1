// Album-level display helpers from catalog music track rows.

int? _looseYearFromTitle(String title) {
  final t = title.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.isEmpty) return null;

  final paren = RegExp(r'\((\d{4})\)|\[(\d{4})\]').firstMatch(t);
  if (paren != null) {
    final raw = paren.group(1) ?? paren.group(2) ?? '';
    final y = int.tryParse(raw);
    if (y != null && y >= 1900 && y <= 2100) return y;
  }

  final tail = RegExp(
    r'[.\s_\-]*(?:\(|\[)?((?:19|20)\d{2})(?:\)|\])?\s*$',
  ).firstMatch(t);
  if (tail != null) {
    final y = int.tryParse(tail.group(1)!);
    if (y != null && y >= 1900 && y <= 2100) return y;
  }

  final prefix = RegExp(r'^((?:19|20)\d{2})\s*[-–—]\s').firstMatch(t);
  if (prefix != null) {
    final y = int.tryParse(prefix.group(1)!);
    if (y != null && y >= 1900 && y <= 2100) return y;
  }

  return null;
}

String? _yearFromTrackPath(Map<String, dynamic> track) {
  final pathAlbum = '${track['pathAlbum'] ?? ''}'.trim();
  if (pathAlbum.isNotEmpty) {
    final y = _looseYearFromTitle(pathAlbum);
    if (y != null) return '$y';
  }

  final path = '${track['path'] ?? ''}'.trim();
  if (path.isEmpty) return null;
  final segments =
      path.replaceAll('\\', '/').split('/').where((s) => s.isNotEmpty).toList();
  if (segments.length >= 2) {
    final y = _looseYearFromTitle(segments[segments.length - 2]);
    if (y != null) return '$y';
  }
  return null;
}

/// First valid release year from `year`, `musicReleaseDate`, or album folder name.
String? musicAlbumDisplayYear(Iterable<Map<String, dynamic>> tracks) {
  for (final t in tracks) {
    final y = t['year'];
    if (y is int && y >= 1800 && y <= 2100) return '$y';
    if (y is num) {
      final yi = y.toInt();
      if (yi >= 1800 && yi <= 2100) return '$yi';
    }
    final rd = '${t['musicReleaseDate'] ?? ''}'.trim();
    if (rd.length >= 4) {
      final p = int.tryParse(rd.substring(0, 4));
      if (p != null && p >= 1800 && p <= 2100) return '$p';
    }
  }
  for (final t in tracks) {
    final fromPath = _yearFromTrackPath(t);
    if (fromPath != null) return fromPath;
  }
  return null;
}

/// Prefer the longest non-trivial overview (often duplicated on each track).
String? musicAlbumOverview(Iterable<Map<String, dynamic>> tracks) {
  String? best;
  var bestLen = 0;
  for (final t in tracks) {
    final o = t['overview'];
    if (o is! String) continue;
    final text = o.trim();
    if (text.length < 24) continue;
    if (text.length > bestLen) {
      bestLen = text.length;
      best = text;
    }
  }
  return best;
}

/// Year from a single catalog track row.
String? musicTrackDisplayYear(Map<String, dynamic> track) {
  return musicAlbumDisplayYear([track]);
}
