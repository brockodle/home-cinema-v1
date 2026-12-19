import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../library/library_root.dart';

String _apiBaseSlug(String apiBase) {
  final trimmed = apiBase.trim().replaceAll(RegExp(r'/+$'), '');
  final slug = trimmed
      .replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_|_$'), '');
  if (slug.isEmpty) return 'default';
  return slug.length > 80 ? slug.substring(0, 80) : slug;
}

Future<File> _rootsFile(String apiBase) async {
  final dir = await getApplicationSupportDirectory();
  final slug = _apiBaseSlug(apiBase);
  return File('${dir.path}/library_roots_$slug.json');
}

/// On-disk copy of `GET /api/library/roots` for offline `smb://` playback.
class LibraryRootsLocalStore {
  LibraryRootsLocalStore(this.apiBase);

  final String apiBase;

  Future<List<LibraryRootEntry>> readRoots() async {
    try {
      final f = await _rootsFile(apiBase);
      if (!await f.exists()) return const [];
      final text = await f.readAsString();
      final j = jsonDecode(text);
      if (j is! Map<String, dynamic>) return const [];
      final list = j['roots'];
      if (list is! List) return const [];
      final out = <LibraryRootEntry>[];
      for (final e in list) {
        if (e is Map<String, dynamic>) {
          out.add(LibraryRootEntry.fromJson(e));
        } else if (e is Map) {
          out.add(LibraryRootEntry.fromJson(Map<String, dynamic>.from(e)));
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<bool> hasUsableRoots() async {
    final roots = await readRoots();
    return roots.isNotEmpty;
  }

  Future<void> writeRoots(List<LibraryRootEntry> roots) async {
    if (roots.isEmpty) return;
    final f = await _rootsFile(apiBase);
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode({
      'version': 1,
      'roots': roots.map((r) => r.toJson()).toList(),
    }));
  }
}
