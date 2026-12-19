import 'dart:io';

import '../config.dart';
import 'library_root.dart';
import 'ssh_direct_play_url.dart';

/// Map a NAS absolute path onto the local OS mount of the same share.
///
/// [homecinemaDirectMountRoot] is the local directory that mirrors the NAS tree
/// (often `/mnt`, or a cifs/gvfs mount point). Optional
/// [homecinemaDirectMountRemotePrefix] (default `/mnt`) is stripped from the
/// remote absolute path before joining under the mount root when they differ.
///
/// Returns null when the mount is unset, the path cannot be mapped, or the
/// local file does not exist — callers must fall back (VLC SFTP / HTTP).
/// Never copies media into app caches.
String? mapRemoteAbsoluteToLocalMountPath(String remoteAbsolutePath) {
  final remote = remoteAbsolutePath.trim().replaceAll('\\', '/');
  if (remote.isEmpty) return null;
  final absRemote = remote.startsWith('/') ? remote : '/$remote';

  final mountRootRaw = homecinemaDirectMountRoot();
  if (mountRootRaw == null || mountRootRaw.isEmpty) {
    // No explicit mount root: only accept the path if it already exists locally
    // (same machine as the NAS bind-mount, or user already mounted at /mnt/…).
    return File(absRemote).existsSync() ? absRemote : null;
  }

  final mountRoot = mountRootRaw.replaceAll(RegExp(r'/+$'), '');
  final remotePrefix = homecinemaDirectMountRemotePrefix()
      .replaceAll(RegExp(r'/+$'), '');

  String localPath;
  if (mountRoot == remotePrefix ||
      absRemote == remotePrefix ||
      absRemote.startsWith('$remotePrefix/')) {
    if (mountRoot == remotePrefix) {
      localPath = absRemote;
    } else {
      final suffix = absRemote == remotePrefix
          ? ''
          : absRemote.substring(remotePrefix.length);
      localPath = '$mountRoot$suffix'.replaceAll(RegExp(r'/+'), '/');
    }
  } else if (absRemote.startsWith('$mountRoot/')) {
    localPath = absRemote;
  } else {
    // Last resort: treat remote absolute as relative under mount root.
    final stripped = absRemote.replaceFirst(RegExp(r'^/+'), '');
    localPath = '$mountRoot/$stripped'.replaceAll(RegExp(r'/+'), '/');
  }

  if (!File(localPath).existsSync()) return null;
  return localPath;
}

/// `file://` URL for Soft Stack media_kit when the NAS file is OS-mounted locally.
String? localMountPathToFileUrl(String localPath) {
  final p = localPath.trim();
  if (p.isEmpty) return null;
  try {
    return Uri.file(p).toString();
  } catch (_) {
    return null;
  }
}

/// Resolve Soft Stack GPU direct play via OS mount for a library root + rel path.
String? directMountFileUrlFromRootEntry(
  LibraryRootEntry entry,
  String relativePath,
) {
  final base = entry.absoluteBasePath;
  if (base == null || base.isEmpty) return null;
  try {
    safeRelativeLibraryPath(relativePath);
  } catch (_) {
    return null;
  }
  final remoteAbs = posixJoinAbsoluteBase(base, relativePath);
  final local = mapRemoteAbsoluteToLocalMountPath(remoteAbs);
  if (local == null) return null;
  return localMountPathToFileUrl(local);
}

/// Build `file://` from cached roots when the OS mount has the file.
String? directMountFileUrlFromRoots(
  List<LibraryRootEntry> roots,
  int rootId,
  String relativePath,
) {
  for (final r in roots) {
    if (r.id == rootId) {
      return directMountFileUrlFromRootEntry(r, relativePath);
    }
  }
  return null;
}
