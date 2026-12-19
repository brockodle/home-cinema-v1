import '../library/library_root.dart';
import 'metadata_rematch_dialog.dart';

/// Full NAS path for a catalog row (`/mnt/…/Movies/file.mkv`).
String formatCatalogPhysicalPath(
  LibraryRootEntry? root,
  String relPath,
) {
  final rel = normalizeCatalogRelPath(relPath);
  final base = root?.absoluteBasePath
      ?.replaceAll(r'\', '/')
      .replaceAll(RegExp(r'/+$'), '');
  if (base != null && base.isNotEmpty) {
    return rel.isEmpty ? base : '$base/$rel';
  }
  if (root != null && rel.isNotEmpty) {
    return 'root ${root.id}: $rel';
  }
  return rel.isNotEmpty ? rel : '(no path)';
}

LibraryRootEntry? libraryRootById(
  List<LibraryRootEntry> roots,
  int rootId,
) {
  for (final r in roots) {
    if (r.id == rootId) return r;
  }
  return null;
}

String formatCatalogPhysicalPathFromRoots(
  List<LibraryRootEntry> roots,
  int rootId,
  String relPath,
) {
  return formatCatalogPhysicalPath(
    libraryRootById(roots, rootId),
    relPath,
  );
}
