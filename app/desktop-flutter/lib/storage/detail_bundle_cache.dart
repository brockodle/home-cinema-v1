import 'dart:convert';

import 'package:crypto/crypto.dart';

String _apiBaseSlug(String apiBase) {
  final trimmed = apiBase.trim().replaceAll(RegExp(r'/+$'), '');
  final slug = trimmed
      .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (slug.isEmpty) return 'default';
  return slug.length > 80 ? slug.substring(0, 80) : slug;
}

class _DetailBundleEntry {
  _DetailBundleEntry({
    required this.bundle,
    this.catalogRevision,
  });

  final Map<String, dynamic> bundle;
  final int? catalogRevision;
}

/// In-memory LRU for `GET /api/library/item-detail-bundle` (session only).
class DetailBundleCache {
  DetailBundleCache(this.apiBase) {
    final slug = _apiBaseSlug(apiBase);
    _cacheForBase = _stores.putIfAbsent(slug, () => _LruStore(maxEntries: 80));
  }

  static final Map<String, _LruStore> _stores = {};

  final String apiBase;
  late final _LruStore _cacheForBase;

  String _idKey(int root, String path) {
    final raw = utf8.encode('$root\u{0}$path');
    return sha256.convert(raw).toString();
  }

  Future<Map<String, dynamic>?> read({
    required int root,
    required String path,
    int? catalogRevision,
    bool ignoreRevision = false,
  }) async {
    final entry = _cacheForBase.get(_idKey(root, path));
    if (entry == null) return null;
    if (ignoreRevision) return Map<String, dynamic>.from(entry.bundle);
    if (catalogRevision == null) return null;
    if (entry.catalogRevision == null ||
        entry.catalogRevision != catalogRevision) {
      return null;
    }
    return Map<String, dynamic>.from(entry.bundle);
  }

  Future<void> delete({required int root, required String path}) async {
    _cacheForBase.remove(_idKey(root, path));
  }

  Future<void> write({
    required int root,
    required String path,
    int? catalogRevision,
    required Map<String, dynamic> bundle,
  }) async {
    _cacheForBase.put(
      _idKey(root, path),
      _DetailBundleEntry(
        bundle: Map<String, dynamic>.from(bundle),
        catalogRevision: catalogRevision,
      ),
    );
  }
}

class _LruStore {
  _LruStore({required this.maxEntries});

  final int maxEntries;
  final Map<String, _DetailBundleEntry> _map = {};
  final List<String> _order = [];

  _DetailBundleEntry? get(String key) {
    final e = _map[key];
    if (e == null) return null;
    _touch(key);
    return e;
  }

  void put(String key, _DetailBundleEntry entry) {
    if (_map.containsKey(key)) {
      _map[key] = entry;
      _touch(key);
      return;
    }
    while (_order.length >= maxEntries) {
      final oldest = _order.removeAt(0);
      _map.remove(oldest);
    }
    _map[key] = entry;
    _order.add(key);
  }

  void remove(String key) {
    _map.remove(key);
    _order.remove(key);
  }

  void _touch(String key) {
    _order.remove(key);
    _order.add(key);
  }
}
