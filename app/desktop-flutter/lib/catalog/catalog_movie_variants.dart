import 'metadata_rematch_dialog.dart';

int catalogMovieCoerceRoot(dynamic root) {
  if (root is int) return root;
  if (root is num) return root.toInt();
  return int.tryParse('$root') ?? 0;
}

/// Same logical movie on one library root → one group (multiple files = versions).
String movieGroupKey(
  Map<String, dynamic> item, {
  Set<String> splitNormPaths = const {},
}) {
  final r = catalogMovieCoerceRoot(item['root']);
  if (item['pinnedMusicVideo'] == true) {
    return 'r$r:path:${normalizeCatalogRelPath('${item['path'] ?? ''}')}';
  }
  final kind = '${item['kind'] ?? ''}'.toLowerCase();
  if (kind == 'music' || kind == 'music_video') {
    return 'r$r:path:${item['path'] ?? ''}';
  }
  final norm = normalizeCatalogRelPath('${item['path'] ?? ''}');
  if (norm.isNotEmpty && splitNormPaths.contains(norm)) {
    return 'r$r:m:split:$norm';
  }
  final tid = item['tmdbId'];
  if (tid is num && tid > 0) {
    return 'r$r:m:tmdb:${tid.toInt()}';
  }
  var title =
      '${item['title'] ?? item['fileName'] ?? '?'}'.trim().toLowerCase();
  title = title.replaceAll(RegExp(r'\s+'), ' ');
  final y = item['year'];
  if (y is num && y >= 1870 && y <= 2100) {
    return 'r$r:m:title:$title:y${y.toInt()}';
  }
  return 'r$r:m:title:$title';
}

List<Map<String, dynamic>> movieVariantsOf(Map<String, dynamic> item) {
  final v = item['_movieVariants'];
  if (v is List && v.isNotEmpty) {
    final out = <Map<String, dynamic>>[];
    for (final e in v) {
      if (e is Map<String, dynamic>) {
        out.add(e);
      } else if (e is Map) {
        out.add(Map<String, dynamic>.from(e));
      }
    }
    if (out.isNotEmpty) return out;
  }
  return [Map<String, dynamic>.from(item)];
}

/// Find sibling files for the same movie group in [catalogItems].
List<Map<String, dynamic>> findMovieVariants({
  required Iterable<Map<String, dynamic>> catalogItems,
  required Map<String, dynamic> item,
  Set<String> splitNormPaths = const {},
}) {
  final embedded = movieVariantsOf(item);
  if (embedded.length > 1) {
    return embedded;
  }

  final key = movieGroupKey(item, splitNormPaths: splitNormPaths);
  final out = <Map<String, dynamic>>[];
  for (final raw in catalogItems) {
    final cat = '${raw['category'] ?? raw['kind'] ?? ''}'.toLowerCase();
    if (cat != 'movie') continue;
    if (movieGroupKey(raw, splitNormPaths: splitNormPaths) != key) continue;
    out.add(Map<String, dynamic>.from(raw));
  }
  if (out.isEmpty) return [Map<String, dynamic>.from(item)];
  out.sort((a, b) => '${a['path'] ?? ''}'.compareTo('${b['path'] ?? ''}'));
  return out;
}

String movieVariantFileLabel(Map<String, dynamic> v) {
  final fn = v['fileName'];
  if (fn is String && fn.trim().isNotEmpty) return fn.trim();
  final p = '${v['path'] ?? ''}';
  final s = p.replaceAll(r'\', '/');
  final i = s.lastIndexOf('/');
  return i < 0 ? s : s.substring(i + 1);
}

/// Human label with resolution/codec hints from filename when present.
String movieVariantDisplayLabel(Map<String, dynamic> v) {
  final base = movieVariantFileLabel(v);
  final lower = base.toLowerCase();
  final hints = <String>[];
  final res = RegExp(r'\b(2160p|1080p|720p|576p|480p|4k)\b', caseSensitive: false)
      .firstMatch(lower);
  if (res != null) hints.add(res.group(1)!.toUpperCase());
  for (final codec in ['remux', 'bluray', 'web-dl', 'webdl', 'hdtv', 'x265', 'x264', 'hevc', 'av1']) {
    if (lower.contains(codec)) {
      hints.add(codec.toUpperCase());
      break;
    }
  }
  if (hints.isEmpty) return base;
  return '$base (${hints.join(' · ')})';
}

Map<String, dynamic>? catalogRowForRelativePath(
  Iterable<Map<String, dynamic>> catalogItems,
  int root,
  String relativePath,
) {
  final want = normalizeCatalogRelPath(relativePath);
  for (final it in catalogItems) {
    if (catalogMovieCoerceRoot(it['root']) != root) continue;
    if (normalizeCatalogRelPath('${it['path'] ?? ''}') == want) {
      return Map<String, dynamic>.from(it);
    }
  }
  return null;
}
