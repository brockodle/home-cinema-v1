import '../api/homecinema_client.dart';
import 'catalog_errored_items_store.dart';
import 'user_metadata_priority.dart';

String _normalizeRel(String rel) =>
    rel.replaceAll(r'\', '/').replaceAll(RegExp(r'^/+'), '').trim();

/// Result of [preflightTvPathFromDisk] — catalog patch plus resolved path keys.
class TvDiskSyncPreflightResult {
  const TvDiskSyncPreflightResult({
    this.catalogPayload,
    this.resolvedPaths = const [],
  });

  final Map<String, dynamic>? catalogPayload;
  final List<({int root, String path})> resolvedPaths;
}

/// Map catalog paths to on-disk paths after a sync (renamed → [newPath]).
List<({int root, String path})> resolvedPathsFromSyncResult(
  int root,
  List<String> inputPaths,
  Map<String, dynamic> raw,
) {
  final out = <({int root, String path})>[];
  final results = raw['results'];
  final byOld = <String, String>{};
  if (results is List) {
    for (final r in results) {
      if (r is! Map) continue;
      final oldP = _normalizeRel('${r['path'] ?? ''}');
      if (oldP.isEmpty) continue;
      final action = '${r['action'] ?? ''}';
      if (action == 'renamed') {
        final np = _normalizeRel('${r['newPath'] ?? ''}');
        byOld[oldP] = np.isNotEmpty ? np : oldP;
      } else if (action == 'unchanged' || action == 'added') {
        byOld[oldP] = oldP;
      }
    }
  }
  for (final p in inputPaths) {
    final norm = _normalizeRel(p);
    if (norm.isEmpty) continue;
    out.add((root: root, path: byOld[norm] ?? norm));
  }
  return out;
}

Future<void> clearErroredStateForPaths(
  HomeCinemaClient client,
  List<({int root, String path})> paths,
) async {
  final store = catalogErroredItemsStoreFor(client.base);
  for (final t in paths) {
    await store.clear(t.root, t.path);
  }
}

/// Before metadata work: sync filename from disk when paths may have moved.
Future<TvDiskSyncPreflightResult> preflightTvPathFromDisk(
  HomeCinemaClient client, {
  required int root,
  required List<String> paths,
  bool refreshMetadataAfterRename = true,
}) async {
  final norms = paths.map(_normalizeRel).where((s) => s.isNotEmpty).toList();
  if (norms.isEmpty) {
    return const TvDiskSyncPreflightResult();
  }
  final raw = await enqueueUserMetadataWork(
    client,
    () => client.libraryCatalogSyncPathFromDisk(
      root: root,
      paths: norms,
      refreshMetadata: refreshMetadataAfterRename,
    ),
  );
  final resolved = resolvedPathsFromSyncResult(root, norms, raw);
  await clearErroredStateForPaths(client, resolved);
  return TvDiskSyncPreflightResult(
    catalogPayload: raw,
    resolvedPaths: resolved,
  );
}
