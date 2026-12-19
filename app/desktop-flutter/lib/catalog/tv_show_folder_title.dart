/// Mirrors [parseStandardTvShowLayout] in `server/src/library-path-hints.ts` (show title only).
/// Used so the TV tab can group episodes when [tvShowTitle] is missing or was set to the
/// episode title after a partial / unmatched metadata pass.
String? inferTvShowFolderTitleFromRelPath(String relPath) {
  final segs = relPath
      .replaceAll(r'\', '/')
      .split('/')
      .map((s) {
        try {
          return Uri.decodeComponent(s);
        } catch (_) {
          return s;
        }
      })
      .where((s) => s.trim().isNotEmpty)
      .toList();
  if (segs.length < 2) return null;

  String normSeg(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  bool isVideoBasename(String name) {
    final n = name.trim().toLowerCase();
    return RegExp(
      r'\.(mkv|mp4|m4v|avi|mov|webm|ts|m2ts|mpg|mpeg|wmv|flv|ogv)$',
      caseSensitive: false,
    ).hasMatch(n);
  }

  String prettyShowFolderName(String s) =>
      s.replaceAll(RegExp(r'[._]+'), ' ').trim();

  int tvIdx = segs.indexWhere((s) {
    final n = normSeg(s);
    return n == 'tv shows' || n == 'tv-shows';
  });
  final tail = tvIdx >= 0 ? segs.sublist(tvIdx + 1) : segs;
  if (tail.isEmpty) return null;

  final fileSeg = tail.last;
  if (!isVideoBasename(fileSeg)) return null;

  if (tail.length == 1) {
    if (tvIdx >= 0) return 'TV Shows (add series subfolders)';
    return null;
  }

  if (tail.length == 2) {
    final showTitle = prettyShowFolderName(tail[0]);
    return showTitle.isNotEmpty ? showTitle : null;
  }

  bool isSeasonLikeFolder(String name) {
    final t = name.trim();
    if (RegExp(r'^season\s*\d+', caseSensitive: false).hasMatch(t)) {
      return true;
    }
    if (RegExp(r'^s\d{1,2}$', caseSensitive: false).hasMatch(t)) return true;
    if (RegExp(r'^s\d{1,2}(?=[\s._-]|$)', caseSensitive: false).hasMatch(t)) {
      return true;
    }
    if (RegExp(r'^specials?$', caseSensitive: false).hasMatch(t)) return true;
    if (RegExp(r'^extras?$', caseSensitive: false).hasMatch(t)) return true;
    if (RegExp(r'^(?:series|série)\s*(\d{1,2}|[ivx]{1,4})\b',
            caseSensitive: false)
        .hasMatch(t)) {
      return true;
    }
    if (RegExp(r'^book\s*(\d{1,2}|[ivx]{1,4})\b', caseSensitive: false)
        .hasMatch(t)) {
      return true;
    }
    return false;
  }

  if (tvIdx >= 0 && tail.length >= 3) {
    final showTitle = prettyShowFolderName(tail[0]);
    if (showTitle.isEmpty) return null;
    return showTitle;
  }

  final seasonFolder = tail[tail.length - 2];
  final showFolder = tail[tail.length - 3];
  if (isSeasonLikeFolder(seasonFolder)) {
    final showTitle = prettyShowFolderName(showFolder);
    return showTitle.isNotEmpty ? showTitle : null;
  }

  if (tail.length >= 3) {
    final showTitle = prettyShowFolderName(showFolder);
    if (showTitle.isNotEmpty) return showTitle;
  }

  final showTitle = prettyShowFolderName(seasonFolder);
  return showTitle.isNotEmpty ? showTitle : null;
}

/// Group TV rows under one show hub — Plex folder name wins over API [tvShowTitle].
String tvShowGroupingKeyFromItem(Map<String, dynamic> row) {
  final path = '${row['path'] ?? ''}';
  final layout = inferTvShowFolderTitleFromRelPath(path);
  if (layout != null && layout.trim().length >= 2) {
    return layout.trim();
  }
  final explicit = '${row['tvShowTitle'] ?? ''}'.trim();
  if (explicit.isNotEmpty) return explicit;
  return '${row['title'] ?? row['fileName'] ?? '?'}'.trim();
}

/// True when [episode] belongs under a show hub opened for [wantShow] / [tmdbTvId].
bool tvEpisodeBelongsToShowHub(
  Map<String, dynamic> episode,
  String wantShow, {
  int? tmdbTvId,
  int? libraryRoot,
}) {
  if ('${episode['category']}'.toLowerCase() != 'tv') return false;
  if (libraryRoot != null && libraryRoot > 0) {
    final root = episode['root'];
    final r = root is int
        ? root
        : (root is num ? root.toInt() : int.tryParse('$root') ?? 0);
    if (r != libraryRoot) return false;
  }
  final want = wantShow.trim().toLowerCase();
  if (want.isEmpty) return false;
  final layout =
      inferTvShowFolderTitleFromRelPath('${episode['path'] ?? ''}')
          ?.trim()
          .toLowerCase();
  if (layout != null && layout == want) return true;
  final show =
      '${episode['tvShowTitle'] ?? episode['title'] ?? ''}'.trim().toLowerCase();
  if (show == want) return true;
  if (tmdbTvId != null && tmdbTvId > 0) {
    final id = episode['tmdbId'];
    if (id is num && id.toInt() == tmdbTvId) return true;
  }
  return false;
}
