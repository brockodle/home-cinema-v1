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

Future<File> _orderFile(String apiBase) async {
  final dir = await getApplicationSupportDirectory();
  final slug = _apiBaseSlug(apiBase);
  return File('${dir.path}/movie_collection_order_$slug.json');
}

/// Persists manual movie order inside TMDB collections (per server).
class MovieCollectionOrderStore {
  MovieCollectionOrderStore(this.apiBase);

  final String apiBase;

  Map<String, List<String>> _cache = {};
  bool _loaded = false;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _cache = await _readAll();
    _loaded = true;
  }

  Future<Map<String, List<String>>> _readAll() async {
    try {
      final f = await _orderFile(apiBase);
      if (!await f.exists()) return {};
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return {};
      final m = j is Map<String, dynamic> ? j : Map<String, dynamic>.from(j);
      final orders = m['orders'];
      if (orders is! Map) return {};
      final out = <String, List<String>>{};
      for (final e in orders.entries) {
        final key = '${e.key}'.trim();
        if (key.isEmpty) continue;
        final list = e.value;
        if (list is! List) continue;
        final keys = <String>[];
        for (final item in list) {
          if (item is String && item.trim().isNotEmpty) {
            keys.add(item.trim());
          }
        }
        if (keys.isNotEmpty) out[key] = keys;
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeAll(Map<String, List<String>> orders) async {
    final f = await _orderFile(apiBase);
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode({
      'version': 1,
      'orders': orders,
    }));
  }

  List<String>? readOrderSync(String collectionKey) {
    final keys = _cache[collectionKey];
    if (keys == null || keys.isEmpty) return null;
    return List<String>.from(keys);
  }

  Future<List<String>?> readOrder(String collectionKey) async {
    await ensureLoaded();
    return readOrderSync(collectionKey);
  }

  Future<void> writeOrder(String collectionKey, List<String> keys) async {
    await ensureLoaded();
    if (keys.isEmpty) {
      _cache.remove(collectionKey);
    } else {
      _cache[collectionKey] = List<String>.from(keys);
    }
    await _writeAll(_cache);
  }

  Future<void> clearOrder(String collectionKey) async {
    await writeOrder(collectionKey, const []);
  }
}
