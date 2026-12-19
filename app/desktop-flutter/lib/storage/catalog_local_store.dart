import 'dart:convert';

import '../catalog/catalog_session_cache.dart';

/// Parsed catalog payload from `GET /api/library/catalog`.
class CatalogParseResult {
  const CatalogParseResult({
    required this.items,
    this.generatedAt,
    this.catalogRevision,
    this.scanWarnings = const [],
  });

  final List<Map<String, dynamic>> items;
  final String? generatedAt;
  final int? catalogRevision;
  final List<String> scanWarnings;
}

String _scanWarningLine(dynamic x) {
  if (x is String) return x.trim();
  if (x is Map) {
    for (final k in ['message', 'Message', 'msg', 'error', 'reason']) {
      final v = x[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    try {
      return jsonEncode(x);
    } catch (_) {
      return x.toString();
    }
  }
  if (x != null) return x.toString();
  return '';
}

/// Parses the same JSON shape the server returns for `/api/library/catalog`.
CatalogParseResult parseCatalogPayload(Map<String, dynamic> raw) {
  final list = raw['items'];
  final parsed = <Map<String, dynamic>>[];
  if (list is List) {
    for (final e in list) {
      if (e is Map<String, dynamic>) {
        parsed.add(e);
      } else if (e is Map) {
        parsed.add(Map<String, dynamic>.from(e));
      }
    }
  }
  final warnings = <String>[];
  final w = raw['scanWarnings'];
  if (w is List) {
    for (final x in w) {
      final line = _scanWarningLine(x);
      if (line.isNotEmpty) warnings.add(line);
    }
  }
  int? rev;
  final cr = raw['catalogRevision'];
  if (cr is int) {
    rev = cr;
  } else if (cr is num) {
    rev = cr.toInt();
  }

  return CatalogParseResult(
    items: parsed,
    generatedAt: raw['generatedAt']?.toString(),
    catalogRevision: rev,
    scanWarnings: warnings,
  );
}

String catalogItemKeyFromMap(Map<String, dynamic> item) {
  final root = item['root'];
  final ri = root is int
      ? root
      : root is num
          ? root.toInt()
          : 0;
  var p = '${item['path'] ?? ''}'.replaceAll('\\', '/').trim();
  while (p.startsWith('/')) {
    p = p.substring(1);
  }
  p = p.replaceAll(RegExp(r'/+'), '/');
  return '$ri:$p';
}

List<Map<String, dynamic>> _parseCatalogItemList(dynamic list) {
  final out = <Map<String, dynamic>>[];
  if (list is! List) return out;
  for (final e in list) {
    if (e is Map<String, dynamic>) {
      out.add(e);
    } else if (e is Map) {
      out.add(Map<String, dynamic>.from(e));
    }
  }
  return out;
}

Set<String> _parseRemovedKeys(dynamic list) {
  final out = <String>{};
  if (list is! List) return out;
  for (final e in list) {
    if (e is Map) {
      final m = e is Map<String, dynamic> ? e : Map<String, dynamic>.from(e);
      out.add(catalogItemKeyFromMap(m));
    }
  }
  return out;
}

Map<String, dynamic> mergeCatalogChangesIntoSnapshot(
  Map<String, dynamic> snapshot,
  Map<String, dynamic> changes,
) {
  final byKey = <String, Map<String, dynamic>>{};
  for (final m in _parseCatalogItemList(snapshot['items'])) {
    byKey[catalogItemKeyFromMap(m)] = m;
  }
  for (final k in _parseRemovedKeys(changes['removed'])) {
    byKey.remove(k);
  }
  for (final m in _parseCatalogItemList(changes['updated'])) {
    byKey[catalogItemKeyFromMap(m)] = m;
  }
  for (final m in _parseCatalogItemList(changes['added'])) {
    byKey[catalogItemKeyFromMap(m)] = m;
  }

  final merged = Map<String, dynamic>.from(snapshot);
  merged['items'] = byKey.values.toList();
  final cr = changes['catalogRevision'];
  if (cr is int) {
    merged['catalogRevision'] = cr;
  } else if (cr is num) {
    merged['catalogRevision'] = cr.toInt();
  }
  final ga = changes['generatedAt'];
  if (ga is String && ga.isNotEmpty) merged['generatedAt'] = ga;
  final ic = changes['itemCount'];
  if (ic is num) merged['itemCount'] = ic.toInt();
  final w = changes['scanWarnings'];
  if (w is List) {
    merged['scanWarnings'] = w
        .map((x) => _scanWarningLine(x))
        .where((line) => line.isNotEmpty)
        .toList();
  }
  return merged;
}

Map<String, dynamic> mergeUpdatedCatalogItemsIntoSnapshot(
  Map<String, dynamic> snapshot,
  List<dynamic> updatedItems, {
  int? catalogRevision,
}) {
  final byKey = <String, Map<String, dynamic>>{};
  for (final m in _parseCatalogItemList(snapshot['items'])) {
    byKey[catalogItemKeyFromMap(m)] = m;
  }
  for (final e in updatedItems) {
    if (e is Map<String, dynamic>) {
      byKey[catalogItemKeyFromMap(e)] = e;
    } else if (e is Map) {
      final m = Map<String, dynamic>.from(e);
      byKey[catalogItemKeyFromMap(m)] = m;
    }
  }
  final merged = Map<String, dynamic>.from(snapshot);
  merged['items'] = byKey.values.toList();
  if (catalogRevision != null) {
    merged['catalogRevision'] = catalogRevision;
  }
  merged['itemCount'] = byKey.length;
  return merged;
}

/// Session-backed catalog access — no on-disk `library_catalog_*.json` persistence.
class CatalogLocalStore {
  CatalogLocalStore(this.apiBase) {
    CatalogSessionCache.instance.bindApiBase(apiBase);
  }

  final String apiBase;

  Future<bool> hasUsableCatalog() async =>
      CatalogSessionCache.instance.hasUsableCatalog;

  Future<Map<String, dynamic>?> readSnapshot() async =>
      CatalogSessionCache.instance.readSnapshot();

  Future<void> writeSnapshot(Map<String, dynamic> payload) async {
    CatalogSessionCache.instance.writeSnapshot(payload);
  }

  Future<Map<String, dynamic>?> applyCatalogChanges(
    Map<String, dynamic> changes, {
    Map<String, dynamic>? fallbackSnapshot,
  }) async {
    return CatalogSessionCache.instance.applyCatalogChanges(
      changes,
      fallbackSnapshot: fallbackSnapshot,
    );
  }
}
