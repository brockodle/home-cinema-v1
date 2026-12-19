import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../storage/catalog_local_store.dart';

/// In-memory catalog snapshot for the current app session (no disk persistence).
class CatalogSessionCache {
  CatalogSessionCache._();

  static final CatalogSessionCache instance = CatalogSessionCache._();

  String? _apiBase;
  Map<String, dynamic>? _snapshot;

  void bindApiBase(String apiBase) {
    final trimmed = apiBase.trim().replaceAll(RegExp(r'/+$'), '');
    if (_apiBase != trimmed) {
      _apiBase = trimmed;
      _snapshot = null;
    }
  }

  bool get hasUsableCatalog {
    final snap = _snapshot;
    if (snap == null) return false;
    return parseCatalogPayload(snap).items.isNotEmpty;
  }

  Map<String, dynamic>? readSnapshot() {
    final snap = _snapshot;
    if (snap == null) return null;
    return Map<String, dynamic>.from(snap);
  }

  void writeSnapshot(Map<String, dynamic> payload) {
    final normalized = Map<String, dynamic>.from(payload);
    final v = normalized['version'];
    if (v is! int && v is! num) {
      normalized['version'] = 3;
    }
    _snapshot = normalized;
  }

  Map<String, dynamic>? applyCatalogChanges(
    Map<String, dynamic> changes, {
    Map<String, dynamic>? fallbackSnapshot,
  }) {
    final snap = _snapshot ?? fallbackSnapshot;
    if (snap == null) return null;
    final merged = mergeCatalogChangesIntoSnapshot(snap, changes);
    writeSnapshot(merged);
    return merged;
  }

  /// Cleanup of legacy on-disk catalog / detail clones (server is canonical).
  static Future<void> deleteDiskSnapshots() async {
    try {
      final dir = await getApplicationSupportDirectory();
      await for (final ent in dir.list()) {
        final name = ent.uri.pathSegments.last;
        final isLegacyCatalog = (name.startsWith('library_catalog_') ||
                name.startsWith('smb_catalog_')) &&
            name.endsWith('.json');
        final isLegacyRoots = name.startsWith('smb_roots_') &&
            name.endsWith('.json');
        final isLegacyDetailDir = name.startsWith('smb_detail_bundle_') ||
            name.startsWith('detail_bundle_');
        if (ent is File && (isLegacyCatalog || isLegacyRoots)) {
          await ent.delete();
        } else if (ent is Directory && isLegacyDetailDir) {
          await ent.delete(recursive: true);
        }
      }
    } catch (_) {
      /* best-effort */
    }
  }
}
