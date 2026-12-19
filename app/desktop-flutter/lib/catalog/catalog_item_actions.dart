import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_path_display.dart';
import '../catalog/metadata_rematch_dialog.dart';
import '../catalog/user_metadata_priority.dart';
import '../library/library_root.dart';
import '../storage/catalog_local_store.dart';
import '../storage/detail_bundle_cache.dart';
import 'catalog_errored_items_store.dart';

int coerceCatalogItemRootId(dynamic root) {
  if (root is int) return root;
  if (root is num) return root.toInt();
  return int.tryParse('$root') ?? 0;
}

String catalogItemDisplayLabel(Map<String, dynamic> row) {
  final fn = row['fileName'];
  final p = normalizeCatalogRelPath('${row['path'] ?? ''}');
  if (fn is String && fn.trim().isNotEmpty) return fn.trim();
  if (p.isNotEmpty) return p.split('/').last;
  return p.isNotEmpty ? p : 'Item';
}

bool deleteFailureLooksLikeMissingFile(Object e) {
  final s = e.toString().toLowerCase();
  return s.contains('no such file') ||
      s.contains('not found') ||
      s.contains('filenamenotfound') ||
      s.contains('filepathnotfound') ||
      s.contains('enoent') ||
      s.contains('not_on_disk');
}

Future<Map<String, dynamic>> _deleteWithMissingFileFallback({
  required HomeCinemaClient client,
  required int root,
  required String path,
  required bool catalogOnly,
}) async {
  try {
    return await client.deleteLibraryFile(
      root: root,
      path: path,
      catalogOnly: catalogOnly,
    );
  } catch (e) {
    if (!catalogOnly && deleteFailureLooksLikeMissingFile(e)) {
      return client.deleteLibraryFile(
        root: root,
        path: path,
        catalogOnly: true,
      );
    }
    rethrow;
  }
}

/// Confirm and remove a catalog row (NAS delete when present, catalog-only when errored).
Future<bool> confirmAndRemoveCatalogItem({
  required BuildContext context,
  required HomeCinemaClient client,
  required Map<String, dynamic> row,
  required bool isErrored,
  required CatalogLocalStore catalogStore,
  required void Function(Map<String, dynamic> raw) onCatalogApplied,
  List<LibraryRootEntry> libraryRoots = const [],
}) async {
  final p = normalizeCatalogRelPath('${row['path'] ?? ''}');
  if (p.isEmpty) return false;
  final root = coerceCatalogItemRootId(row['root']);
  final label = catalogItemDisplayLabel(row);
  final physical = formatCatalogPhysicalPathFromRoots(libraryRoots, root, p);

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(isErrored ? 'Remove from library?' : 'Delete from NAS?'),
      content: Text(
        isErrored
            ? 'This file is missing or unreadable on the server.\n\n'
                'Remove “$label” from your library catalog?\n\n'
                '$physical'
            : 'Permanently delete this file from the NAS?\n\n'
                '“$label”\n\n'
                '$physical\n\n'
                'This cannot be undone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: isErrored
              ? null
              : FilledButton.styleFrom(
                  backgroundColor: Theme.of(ctx).colorScheme.error,
                  foregroundColor: Theme.of(ctx).colorScheme.onError,
                ),
          child: Text(isErrored ? 'Remove' : 'Delete from NAS'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;

  var catalogOnly = isErrored;
  if (!catalogOnly) {
    try {
      final verifyErr = await client.verifyLibraryFilePlayback(p, root: root);
      if (verifyErr != null) {
        catalogOnly = true;
        await catalogErroredItemsStoreFor(client.base).markErrored(
          root,
          p,
          reason: 'verify_failed',
        );
      }
    } catch (_) {
      /* proceed — server delete handles missing files */
    }
  }

  try {
    final raw = await withUserMetadataPriority(
      client,
      () => _deleteWithMissingFileFallback(
        client: client,
        root: root,
        path: p,
        catalogOnly: catalogOnly,
      ),
    );
    await catalogStore.writeSnapshot(raw);
    await catalogErroredItemsStoreFor(client.base).clear(root, p);
    final detailCache = DetailBundleCache(client.base);
    await detailCache.delete(root: root, path: p);
    onCatalogApplied(raw);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            catalogOnly ? 'Removed from library.' : 'File deleted from NAS.',
          ),
        ),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Remove failed: $e')),
      );
    }
    return false;
  }
}

/// Remove multiple missing catalog rows (catalog-only).
Future<bool> confirmAndRemoveCatalogItems({
  required BuildContext context,
  required HomeCinemaClient client,
  required List<Map<String, dynamic>> rows,
  required CatalogLocalStore catalogStore,
  required void Function(Map<String, dynamic> raw) onCatalogApplied,
  List<LibraryRootEntry> libraryRoots = const [],
}) async {
  final targets = <({int root, String path, String label})>[];
  for (final row in rows) {
    final p = normalizeCatalogRelPath('${row['path'] ?? ''}');
    if (p.isEmpty) continue;
    final root = coerceCatalogItemRootId(row['root']);
    targets.add((root: root, path: p, label: catalogItemDisplayLabel(row)));
  }
  if (targets.isEmpty) return false;

  final preview = targets
      .take(6)
      .map((t) => '• ${t.label}')
      .join('\n');
  final more = targets.length > 6 ? '\n…and ${targets.length - 6} more' : '';

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        targets.length == 1
            ? 'Remove from library?'
            : 'Remove ${targets.length} items from library?',
      ),
      content: Text(
        'These files are missing on the server.\n\n'
        '$preview$more',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(targets.length == 1 ? 'Remove' : 'Remove all'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;

  Map<String, dynamic>? lastPayload;
  final erroredStore = catalogErroredItemsStoreFor(client.base);
  final detailCache = DetailBundleCache(client.base);
  try {
    for (final t in targets) {
      lastPayload = await withUserMetadataPriority(
        client,
        () => _deleteWithMissingFileFallback(
          client: client,
          root: t.root,
          path: t.path,
          catalogOnly: true,
        ),
      );
      await erroredStore.clear(t.root, t.path);
      await detailCache.delete(root: t.root, path: t.path);
    }
    if (lastPayload != null) {
      await catalogStore.writeSnapshot(lastPayload);
      onCatalogApplied(lastPayload);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            targets.length == 1
                ? 'Removed from library.'
                : 'Removed ${targets.length} items from library.',
          ),
        ),
      );
    }
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Remove failed: $e')),
      );
    }
    return false;
  }
}

/// Success snackbar or immediate remove dialog for sync-path-from-disk results.
Future<void> showDiskSyncResultSnackBar(
  BuildContext context, {
  required int root,
  required Map<String, dynamic> raw,
  required HomeCinemaClient client,
  required CatalogLocalStore catalogStore,
  required void Function(Map<String, dynamic> raw) onCatalogApplied,
  List<LibraryRootEntry> libraryRoots = const [],
  List<Map<String, dynamic>> catalogRows = const [],
}) async {
  final results = raw['results'];
  if (results is! List || results.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Filename on disk matches the catalog.')),
      );
    }
    return;
  }

  final renamed = <Map<String, dynamic>>[];
  final missing = <Map<String, dynamic>>[];
  final added = <Map<String, dynamic>>[];
  var unchangedCount = 0;
  for (final r in results) {
    if (r is! Map) continue;
    final m = Map<String, dynamic>.from(r);
    switch ('${m['action'] ?? ''}') {
      case 'renamed':
        renamed.add(m);
      case 'not_on_disk':
        missing.add(m);
      case 'added':
        added.add(m);
      case 'unchanged':
        unchangedCount++;
    }
  }

  if (missing.isNotEmpty) {
    final missingRows = <Map<String, dynamic>>[];
    for (final m in missing) {
      final p = '${m['path'] ?? ''}'.trim();
      if (p.isEmpty) continue;
      Map<String, dynamic>? row;
      for (final c in catalogRows) {
        if (coerceCatalogItemRootId(c['root']) != root) continue;
        if (normalizeCatalogRelPath('${c['path'] ?? ''}') ==
            normalizeCatalogRelPath(p)) {
          row = c;
          break;
        }
      }
      missingRows.add(row ?? {'root': root, 'path': p});
    }
    if (missingRows.isNotEmpty && context.mounted) {
      await confirmAndRemoveCatalogItems(
        context: context,
        client: client,
        rows: missingRows,
        catalogStore: catalogStore,
        onCatalogApplied: onCatalogApplied,
        libraryRoots: libraryRoots,
      );
    }
    if (!context.mounted) return;
    if (renamed.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            renamed.length == 1
                ? 'Filename updated from disk and metadata refreshed.'
                : 'Updated ${renamed.length} renamed file(s) from disk.',
          ),
        ),
      );
    } else if (added.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added.length == 1
                ? 'Discovered 1 new file in folder and added to catalog.'
                : 'Discovered ${added.length} new files in folder and added to catalog.',
          ),
        ),
      );
    }
    return;
  }

  String snack;
  if (renamed.isNotEmpty) {
    snack = renamed.length == 1
        ? 'Filename updated from disk and metadata refreshed.'
        : 'Updated ${renamed.length} renamed file(s) from disk.';
  } else if (added.isNotEmpty) {
    snack = added.length == 1
        ? 'Discovered 1 new file in folder and added to catalog.'
        : 'Discovered ${added.length} new files in folder and added to catalog.';
  } else if (unchangedCount == results.length) {
    snack = 'Filename on disk matches the catalog.';
  } else {
    final firstMsg = results.cast<Map?>().firstWhere(
          (r) => r != null && r['message'] is String,
          orElse: () => null,
        );
    snack = firstMsg != null
        ? '${firstMsg['message']}'
        : 'Could not sync filename from disk.';
  }

  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(snack)),
    );
  }
}
