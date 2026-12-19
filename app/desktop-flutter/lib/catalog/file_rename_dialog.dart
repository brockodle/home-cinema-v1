import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import 'metadata_rematch_dialog.dart';
import '../storage/detail_bundle_cache.dart';

String _renamedCatalogPath(String catalogPath, String newFileName) {
  final oldNorm = normalizeCatalogRelPath(catalogPath);
  final slash = oldNorm.lastIndexOf('/');
  return slash < 0
      ? newFileName
      : '${oldNorm.substring(0, slash + 1)}$newFileName';
}

/// Drop stale detail bundles so episode stills re-fetch after a path change.
Future<void> invalidateDetailBundlesForRename({
  required String apiBase,
  required int root,
  required String oldCatalogPath,
  required String newFileName,
}) async {
  final cache = DetailBundleCache(apiBase);
  final oldNorm = normalizeCatalogRelPath(oldCatalogPath);
  final newNorm = normalizeCatalogRelPath(
    _renamedCatalogPath(oldCatalogPath, newFileName),
  );
  await cache.delete(root: root, path: oldNorm);
  if (newNorm != oldNorm) {
    await cache.delete(root: root, path: newNorm);
  }
}

/// Renames the underlying file on the server (same folder; new basename only).
///
/// When [refreshLibraryListing] is set, the success snackbar includes **Refresh listing**,
/// which runs an incremental library catalog reconcile (same as the library sync control).
Future<void> openRenameFileDialog(
  BuildContext context, {
  required HomeCinemaClient client,
  required int root,
  required String catalogPath,
  required String currentFileName,
  Future<void> Function(
    Map<String, dynamic> catalogPayload,
    String newFileName,
  )? onRenamed,
  Future<void> Function()? refreshLibraryListing,
}) async {
  final nameRaw = await showDialog<String?>(
    context: context,
    builder: (ctx) {
      return _RenameFileDialog(initialName: currentFileName);
    },
  );
  if (nameRaw == null || !context.mounted) return;
  final name = nameRaw.trim();
  if (name.isEmpty ||
      name.contains('/') ||
      name.contains(r'\') ||
      name.contains(':')) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invalid file name.')),
    );
    return;
  }
  if (name == currentFileName.trim()) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'That is already the file name. Change the name to rename, or cancel.',
        ),
      ),
    );
    return;
  }
  try {
    final applied = await client.renameLibraryFile(
      root: root,
      path: catalogPath,
      newFileName: name,
    );
    await invalidateDetailBundlesForRename(
      apiBase: client.base,
      root: root,
      oldCatalogPath: catalogPath,
      newFileName: name,
    );
    final cb = onRenamed;
    if (cb != null) {
      await cb(applied, name);
    }
    if (!context.mounted) return;
    final listingRefresh = refreshLibraryListing;
    if (listingRefresh != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('File renamed on the library.'),
          action: SnackBarAction(
            label: 'Refresh listing',
            onPressed: () {
              unawaited(listingRefresh());
            },
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('File renamed on the library.')),
      );
    }
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Could not rename.\n${rematchUserFacingApiError(client.base, e)}',
        ),
      ),
    );
  }
}

class _RenameFileDialog extends StatefulWidget {
  const _RenameFileDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameFileDialog> createState() => _RenameFileDialogState();
}

class _RenameFileDialogState extends State<_RenameFileDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename file on server'),
      content: TextField(
        controller: _controller,
        decoration: const InputDecoration(
          labelText: 'New file name',
          hintText: 'Include extension, e.g. Movie (2002).mkv',
        ),
        autofocus: true,
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Rename'),
        ),
      ],
    );
  }
}
