import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../catalog/movie_browse_page_size.dart';

String _apiBaseSlug(String apiBase) {
  final trimmed = apiBase.trim().replaceAll(RegExp(r'/+$'), '');
  final slug = trimmed
      .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (slug.isEmpty) return 'default';
  return slug.length > 80 ? slug.substring(0, 80) : slug;
}

Future<File> _prefsFile(String apiBase) async {
  final dir = await getApplicationSupportDirectory();
  final slug = _apiBaseSlug(apiBase);
  return File('${dir.path}/movie_browse_preferences_$slug.json');
}

/// Persists Movies tab Flat browse page size per server.
class MovieBrowsePreferencesStore {
  MovieBrowsePreferencesStore(this.apiBase);

  final String apiBase;

  Future<MovieBrowsePageSize> readPageSize() async {
    try {
      final f = await _prefsFile(apiBase);
      if (!await f.exists()) return MovieBrowsePageSize.defaultChoice;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return MovieBrowsePageSize.defaultChoice;
      final m = j is Map<String, dynamic> ? j : Map<String, dynamic>.from(j);
      final limit = m['pageSizeLimit'];
      if (limit is int) {
        return MovieBrowsePageSize.fromStoredValue(limit) ??
            MovieBrowsePageSize.defaultChoice;
      }
      if (limit is num) {
        return MovieBrowsePageSize.fromStoredValue(limit.toInt()) ??
            MovieBrowsePageSize.defaultChoice;
      }
      return MovieBrowsePageSize.defaultChoice;
    } catch (_) {
      return MovieBrowsePageSize.defaultChoice;
    }
  }

  Future<void> writePageSize(MovieBrowsePageSize size) async {
    final f = await _prefsFile(apiBase);
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode({
      'version': 1,
      'pageSizeLimit': size.apiLimit,
    }));
  }
}
