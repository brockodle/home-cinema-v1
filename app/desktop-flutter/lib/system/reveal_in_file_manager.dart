import 'dart:io';

import 'package:flutter/foundation.dart';

import '../library/direct_mount_url.dart';
import '../library/library_root.dart';

/// Result of resolving a library file to a local OS path for file-manager reveal.
class RevealInFileManagerResult {
  const RevealInFileManagerResult({
    this.localFilePath,
    this.parentOpened = false,
    this.errorMessage,
  });

  final String? localFilePath;
  final bool parentOpened;
  final String? errorMessage;

  bool get ok => parentOpened;
}

/// Open the parent folder of [localFilePath] in the desktop file manager (Linux: xdg-open).
Future<bool> openParentFolderInFileManager(String localFilePath) async {
  final file = File(localFilePath);
  if (!await file.exists()) return false;
  final parent = file.parent.path;
  try {
    await Process.start(
      'xdg-open',
      [parent],
      mode: ProcessStartMode.detached,
    );
    return true;
  } catch (e, st) {
    if (kDebugMode) {
      debugPrint('[Home Cinema] xdg-open folder failed: $e\n$st');
    }
    return false;
  }
}

/// Map library root + relative path → local mount file, then open its parent folder.
Future<RevealInFileManagerResult> revealLibraryFileInFileManager({
  required List<LibraryRootEntry> roots,
  required int rootId,
  required String relativePath,
  String? nasAbsolutePathHint,
}) async {
  String? local;
  final fileUrl = directMountFileUrlFromRoots(roots, rootId, relativePath);
  if (fileUrl != null && fileUrl.startsWith('file://')) {
    try {
      local = Uri.parse(fileUrl).toFilePath();
    } catch (_) {
      local = null;
    }
  }
  final absHint = (nasAbsolutePathHint ?? '').trim();
  if ((local == null || local.isEmpty) && absHint.isNotEmpty) {
    local = mapRemoteAbsoluteToLocalMountPath(absHint);
  }
  if (local == null || local.isEmpty) {
    return RevealInFileManagerResult(
      errorMessage: absHint.isNotEmpty
          ? 'File is only reachable over the network. Mount the library locally '
              '(HOMECINEMA_DIRECT_MOUNT_ROOT) to open it in the file manager.\n$absHint'
          : 'No local path available. Set HOMECINEMA_DIRECT_MOUNT_ROOT to open '
              'library folders in the file manager.',
    );
  }
  final normalized = local;
  if (!await File(normalized).exists()) {
    return RevealInFileManagerResult(
      localFilePath: normalized,
      errorMessage:
          'Mapped local file is missing. Check HOMECINEMA_DIRECT_MOUNT_ROOT.\n$normalized',
    );
  }
  final opened = await openParentFolderInFileManager(normalized);
  if (!opened) {
    return RevealInFileManagerResult(
      localFilePath: normalized,
      errorMessage: 'Could not open the folder in the file manager.',
    );
  }
  return RevealInFileManagerResult(
    localFilePath: normalized,
    parentOpened: true,
  );
}
