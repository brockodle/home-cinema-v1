import '../config.dart';
import 'ssh_direct_play_url.dart';
import 'library_root.dart';

/// One path component for an `smb://` MRL — mirrors `server/src/smb-mrl.ts`.
String mrlPathSegment(String seg) {
  return Uri.encodeComponent(seg).replaceAll('%20', ' ');
}

/// `smb://` location for the same file the server reads (host/share/path).
String targetToDirectPlayUrl(DirectPlayTarget t) {
  final host = t.host.contains(':') ? '[${t.host}]' : t.host;
  final sharePart = mrlPathSegment(t.share);
  final rel = t.path.replaceAll(RegExp(r'^/+'), '').split('/').where((s) => s.isNotEmpty);
  final pathPart = rel.map(mrlPathSegment).join('/');
  return pathPart.isNotEmpty
      ? 'smb://$host/$sharePart/$pathPart'
      : 'smb://$host/$sharePart';
}

/// Sanitize a server-issued direct-play URL for this desktop (reject NAS `file://`).
String? clientUsableDirectPlayUrl(String? url) {
  final t = url?.trim() ?? '';
  if (t.isEmpty) return null;
  if (isServerLocalFileDirectPlayUrl(t) && homecinemaApiHostIsRemote()) {
    return null;
  }
  if (t.toLowerCase().startsWith('ssh://') ||
      t.toLowerCase().startsWith('smb://') ||
      t.toLowerCase().startsWith('sftp://')) {
    return t;
  }
  if (isServerLocalFileDirectPlayUrl(t) && !homecinemaApiHostIsRemote()) {
    return t;
  }
  return null;
}

/// Build direct-play URL for a catalog row using cached library roots (no server).
String? directPlayUrlFromRoots(
  List<LibraryRootEntry> roots,
  int rootId,
  String relativePath,
) {
  LibraryRootEntry? entry;
  for (final r in roots) {
    if (r.id == rootId) {
      entry = r;
      break;
    }
  }
  if (entry == null) return null;

  final sshHost = homecinemaLibrarySshHost();
  if (sshHost.isNotEmpty) {
    final sshUrl = sshDirectPlayUrlFromRootEntry(
      entry,
      relativePath,
      sshHost: sshHost,
    );
    if (sshUrl != null && sshUrl.isNotEmpty) return sshUrl;
    return null;
  }

  final scheme = entry.url.trim().toLowerCase();
  if (!scheme.startsWith('smb://')) return null;
  try {
    final target = libraryPathToTarget(entry.toLibraryRoot(), relativePath);
    return targetToDirectPlayUrl(target);
  } catch (_) {
    return null;
  }
}
