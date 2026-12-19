import '../api/homecinema_client.dart';
import '../config.dart';
import '../library/direct_mount_url.dart';
import '../library/direct_play_url.dart';
import '../library/library_root.dart';
import 'library_roots_local_store.dart';

/// Resolves direct-play URLs (`ssh://`, `smb://`, OS-mounted `file://`) locally
/// first, then via the API.
class DirectPlayResolver {
  DirectPlayResolver(this.apiBase) : _rootsStore = LibraryRootsLocalStore(apiBase);

  final String apiBase;
  final LibraryRootsLocalStore _rootsStore;

  Future<List<LibraryRootEntry>> cachedRoots() => _rootsStore.readRoots();

  Future<void> refreshRootsFromServer(HomeCinemaClient client) async {
    try {
      final roots = await client.libraryRoots();
      if (roots.isNotEmpty) {
        await _rootsStore.writeRoots(roots);
      }
    } catch (_) {
      /* keep cached roots */
    }
  }

  /// Local-only direct URL when roots + SSH host are cached on disk.
  Future<String?> resolveLocal({
    required int rootId,
    required String relativePath,
  }) async {
    if (!homecinemaPlaybackPreferDirectNetwork()) return null;
    final roots = await _rootsStore.readRoots();
    return directPlayUrlFromRoots(roots, rootId, relativePath);
  }

  /// Soft Stack media_kit: OS-mounted `file://` of the NAS path when present.
  /// Does not stage bytes into app caches. Null → caller uses VLC SFTP / HTTP.
  Future<String?> resolveMountFile({
    required int rootId,
    required String relativePath,
  }) async {
    final roots = await _rootsStore.readRoots();
    return directMountFileUrlFromRoots(roots, rootId, relativePath);
  }

  /// Cached roots first; falls back to `GET …/direct-url` when [client] is set.
  Future<String?> resolve({
    required int rootId,
    required String relativePath,
    HomeCinemaClient? client,
    String? metaDirectPlayUrl,
  }) async {
    final fromMeta = clientUsableDirectPlayUrl(metaDirectPlayUrl);
    if (fromMeta != null && fromMeta.isNotEmpty) return fromMeta;

    final local = await resolveLocal(
      rootId: rootId,
      relativePath: relativePath,
    );
    if (local != null && local.isNotEmpty) return local;

    if (client == null) return null;
    final fromApi = await client.libraryDirectPlaybackUrl(relativePath, root: rootId);
    return clientUsableDirectPlayUrl(fromApi);
  }
}
