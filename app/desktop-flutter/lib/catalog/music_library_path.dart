// Folder-based music library layout (mirrors server library-path-hints.ts).

import '../api/homecinema_client.dart';

const _audioExtensions = {
  'mp3',
  'flac',
  'm4a',
  'aac',
  'opus',
  'ogg',
  'wav',
  'wma',
};

bool _isAudioFile(String name) {
  final parts = name.split('.');
  if (parts.length < 2) return false;
  return _audioExtensions.contains(parts.last.toLowerCase());
}

String _normalizeDirSegment(String name) {
  return name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

bool _pathSegmentIsMusicSilo(String name) {
  final s = _normalizeDirSegment(name);
  if (s == 'music' || s == 'music library') return true;
  if (s.startsWith('music(')) return true;
  return false;
}

String _prettyFolderName(String s) {
  return s.replaceAll(RegExp(r'[._]+'), ' ').trim();
}

List<String> _pathSegments(String relPath) {
  return relPath
      .replaceAll('\\', '/')
      .split('/')
      .where((s) => s.isNotEmpty)
      .map((s) {
        try {
          return Uri.decodeComponent(s);
        } catch (_) {
          return s;
        }
      })
      .toList();
}

/// `Music/<Artist>/<Album>/track` layout — folder names when present.
({String? pathArtist, String? pathAlbum}) parseStandardMusicLayout(
  String relPath,
) {
  final segs = _pathSegments(relPath);
  if (segs.length < 2) return (pathArtist: null, pathAlbum: null);

  var musicIdx = -1;
  for (var i = 0; i < segs.length; i++) {
    if (_pathSegmentIsMusicSilo(segs[i])) musicIdx = i;
  }
  final tail = musicIdx >= 0 ? segs.sublist(musicIdx + 1) : segs;

  final fileSeg = tail.last;
  if (!_isAudioFile(fileSeg)) return (pathArtist: null, pathAlbum: null);
  if (tail.length < 2) return (pathArtist: null, pathAlbum: null);

  // Artist is always the first folder directly under the music library silo.
  final pathArtist = _prettyFolderName(tail[0]);
  if (pathArtist.isEmpty) return (pathArtist: null, pathAlbum: null);

  if (tail.length == 2) {
    return (pathArtist: pathArtist, pathAlbum: null);
  }

  final pathAlbum = _prettyFolderName(tail[1]);
  return (
    pathArtist: pathArtist,
    pathAlbum: pathAlbum.isEmpty ? null : pathAlbum,
  );
}

/// Strict folder layout only — never filename/tag credits.
({String? pathArtist, String? pathAlbum}) strictMusicFolderFieldsFromPath(
  String relPath,
) {
  return parseStandardMusicLayout(relPath);
}

final _musicArtistFeatSuffix = RegExp(
  r'\s+(?:feat\.?|ft\.?|featuring)\s+',
  caseSensitive: false,
);

/// Strip top-level folder guest credits (`Artist feat Guest`) for grid grouping.
String musicArtistGroupingKey(String folderArtist) {
  final trimmed = folderArtist.trim();
  if (trimmed.isEmpty) return 'Unknown artist';
  final match = _musicArtistFeatSuffix.firstMatch(trimmed);
  if (match != null) {
    final primary = trimmed.substring(0, match.start).trim();
    if (primary.isNotEmpty) return primary;
  }
  return trimmed;
}

/// Thin-client artist index stub path (`__artist__/<name>`), not a real file.
bool musicIsThinArtistIndexStub(Map<String, dynamic> item) {
  final path = '${item['path'] ?? ''}'.replaceAll('\\', '/').trim();
  return path.startsWith('__artist__/');
}

/// Thin-client album index stub (synthetic `Music/<artist>/<album>/__.flac`).
bool musicIsThinAlbumIndexStub(Map<String, dynamic> item) {
  return item['musicIndexStub'] == 'album';
}

/// Authoritative artist grouping key — first folder under Music only; never ID3 credits.
/// Thin artist-index stubs use `__artist__/<name>` (not an audio path); honor that name.
String musicArtistKeyFromItem(Map<String, dynamic> item) {
  for (final rel in _musicItemPathCandidates(item)) {
    final layout = parseStandardMusicLayout(rel);
    if (layout.pathArtist != null && layout.pathArtist!.trim().isNotEmpty) {
      return musicArtistGroupingKey(layout.pathArtist!.trim());
    }
    final normalized = rel.replaceAll('\\', '/').trim();
    const stubPrefix = '__artist__/';
    if (normalized.startsWith(stubPrefix)) {
      final name = normalized.substring(stubPrefix.length).trim();
      if (name.isNotEmpty) return musicArtistGroupingKey(name);
    }
  }
  return 'Unknown artist';
}

/// Album folder name from path layout, then catalog [album]/[pathAlbum].
String musicAlbumNameFromItem(Map<String, dynamic> item) {
  for (final rel in _musicItemPathCandidates(item)) {
    final layout = parseStandardMusicLayout(rel);
    if (layout.pathAlbum != null && layout.pathAlbum!.trim().isNotEmpty) {
      return layout.pathAlbum!.trim();
    }
  }
  final album = '${item['album'] ?? item['pathAlbum'] ?? ''}'.trim();
  if (album.isNotEmpty) return album;
  return 'Unknown album';
}

/// Catalog-relative path prefix for an artist folder (for scoped NAS discovery).
String? musicArtistFolderPrefixFromPath(String relPath) {
  final segs = _pathSegments(relPath);
  if (segs.length < 2) return null;
  final fileSeg = segs.last;
  if (!_isAudioFile(fileSeg)) return null;

  var musicIdx = -1;
  for (var i = 0; i < segs.length; i++) {
    if (_pathSegmentIsMusicSilo(segs[i])) musicIdx = i;
  }
  final artistIdx = musicIdx >= 0 ? musicIdx + 1 : 0;
  if (artistIdx >= segs.length - 1) return null;
  return segs.sublist(0, artistIdx + 1).join('/');
}

/// Root id + artist-folder prefix from any track in the group.
({int root, String prefix})? musicArtistFolderScopeFromTracks(
  Iterable<Map<String, dynamic>> tracks,
) {
  for (final t in tracks) {
    final path = '${t['path'] ?? ''}'.trim();
    if (path.isEmpty) continue;
    final prefix = musicArtistFolderPrefixFromPath(path);
    if (prefix == null || prefix.isEmpty) continue;
    final rootRaw = t['root'];
    final rootId = rootRaw is num
        ? rootRaw.toInt()
        : int.tryParse('$rootRaw');
    if (rootId == null) continue;
    return (root: rootId, prefix: prefix);
  }
  return null;
}

Iterable<String> _musicItemPathCandidates(Map<String, dynamic> item) sync* {
  final path = item['path'];
  if (path is String && path.trim().isNotEmpty) {
    yield path.trim();
  }
  final fileName = item['fileName'];
  if (fileName is String && fileName.trim().isNotEmpty) {
    yield fileName.trim();
  }
}

/// Fix stale catalog rows that stored collaboration strings as pathArtist.
Map<String, dynamic> repairMusicCatalogItem(Map<String, dynamic> item) {
  if (item['category'] != 'music') return item;
  final path = item['path'];
  if (path is! String || path.trim().isEmpty) return item;
  final layout = strictMusicFolderFieldsFromPath(path.trim());
  final inferred = layout.pathArtist?.trim();
  if (inferred == null || inferred.isEmpty) return item;
  final cur = '${item['pathArtist'] ?? ''}'.trim();
  final curArtist = '${item['artist'] ?? ''}'.trim();
  final needsPathArtist =
      cur.isEmpty || cur.toLowerCase() != inferred.toLowerCase();
  final needsArtist =
      curArtist.isEmpty || curArtist.toLowerCase() != inferred.toLowerCase();
  if (!needsPathArtist && !needsArtist) return item;
  final next = Map<String, dynamic>.from(item);
  if (needsPathArtist) next['pathArtist'] = inferred;
  if (layout.pathAlbum != null && layout.pathAlbum!.trim().isNotEmpty) {
    next['pathAlbum'] = layout.pathAlbum!.trim();
  }
  if (needsArtist) next['artist'] = inferred;
  return next;
}

/// Server-cached Fanart portrait key stamped on catalog rows during profiles refresh.
String musicArtistPortraitLocalKeyForTrackGroup(
  Iterable<Map<String, dynamic>> tracks,
) {
  for (final t in tracks) {
    final k = '${t['artistPortraitLocalKey'] ?? ''}'.trim();
    if (k.isNotEmpty) return k;
  }
  return '';
}

/// `GET …/music/artist-meta` portrait file key (Fanart → poster cache).
String musicArtistPortraitKeyFromArtistMeta(Map<String, dynamic> raw) {
  if (raw['ok'] != true) return '';
  final meta = raw['meta'];
  if (meta is! Map) return '';
  final lk = meta['posterLocalKey'];
  if (lk is String && lk.trim().isNotEmpty) return lk.trim();
  return '';
}

/// Catalog portrait key first, then artist-meta cache key when MBID is known.
Future<String> resolveMusicArtistPortraitLocalKey(
  HomeCinemaClient client,
  Iterable<Map<String, dynamic>> tracks,
) async {
  final fromCatalog = musicArtistPortraitLocalKeyForTrackGroup(tracks);
  if (fromCatalog.isNotEmpty) return fromCatalog;
  final mbid = musicArtistMbidForTrackGroup(tracks);
  if (mbid.isEmpty) return '';
  try {
    final raw = await client.libraryMusicArtistMeta(artistMbid: mbid);
    return musicArtistPortraitKeyFromArtistMeta(raw);
  } catch (_) {
    return '';
  }
}

/// Prefer the folder-artist MBID shared by most tracks in a group.
String musicArtistMbidForTrackGroup(Iterable<Map<String, dynamic>> tracks) {
  final counts = <String, int>{};
  for (final t in tracks) {
    final m = '${t['musicArtistMbid'] ?? ''}'.trim();
    if (m.isEmpty) continue;
    counts[m] = (counts[m] ?? 0) + 1;
  }
  if (counts.isEmpty) return '';
  final sorted = counts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return sorted.first.key;
}
