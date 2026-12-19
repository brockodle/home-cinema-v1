import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

String _apiBaseSlug(String apiBase) {
  final trimmed = apiBase.trim().replaceAll(RegExp(r'/+$'), '');
  final slug = trimmed
      .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (slug.isEmpty) return 'default';
  return slug.length > 80 ? slug.substring(0, 80) : slug;
}

Future<File> _splitFile(String apiBase) async {
  final dir = await getApplicationSupportDirectory();
  final slug = _apiBaseSlug(apiBase);
  return File('${dir.path}/movie_version_split_$slug.json');
}

/// Paths (normalized like the server catalog) for movie files the user chose to
/// list separately instead of merging with same-TMDB siblings.
class MovieVersionSplitStore {
  MovieVersionSplitStore(this.apiBase);

  final String apiBase;

  Future<Set<String>> readPaths() async {
    try {
      final f = await _splitFile(apiBase);
      if (!await f.exists()) return {};
      final j = jsonDecode(await f.readAsString());
      if (j is! List) return {};
      final out = <String>{};
      for (final e in j) {
        if (e is String && e.trim().isNotEmpty) out.add(e.trim());
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> writePaths(Set<String> paths) async {
    final f = await _splitFile(apiBase);
    final list = paths.toList()..sort();
    await f.writeAsString(jsonEncode(list));
  }
}
