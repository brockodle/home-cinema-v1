import 'dart:async';

import '../api/homecinema_client.dart';
import '../screens/library/browse/library_browse_common.dart';

/// Thin splash: meta + first browse pages only (no full catalog download).
class ThinSplashBootstrap {
  const ThinSplashBootstrap({
    required this.catalogRevision,
    required this.itemCount,
    required this.generatedAt,
    required this.movieBrowseRows,
    required this.tvBrowseRows,
    this.musicBrowseRows = const [],
    this.musicVideoBrowseRows = const [],
    this.categoryCounts = const {},
  });

  final int? catalogRevision;
  final int itemCount;
  final String? generatedAt;
  final List<Map<String, dynamic>> movieBrowseRows;
  final List<Map<String, dynamic>> tvBrowseRows;
  final List<Map<String, dynamic>> musicBrowseRows;
  final List<Map<String, dynamic>> musicVideoBrowseRows;

  /// Per-category item counts from `/catalog/meta` (movie, tv, music, music_video, …).
  final Map<String, int> categoryCounts;
}

Future<ThinSplashBootstrap?> fetchThinSplashBootstrap(
  HomeCinemaClient client, {
  required void Function(String label, double fraction) onProgress,
}) async {
  onProgress('Loading library meta…', 0.12);
  final meta = await client.libraryCatalogMeta();
  if (meta['ok'] != true) return null;
  final itemCount = (meta['itemCount'] as num?)?.toInt() ?? 0;
  final categoryCounts = _parseCategoryCounts(meta['categoryCounts']);
  if (itemCount <= 0) {
    return ThinSplashBootstrap(
      catalogRevision: (meta['catalogRevision'] as num?)?.toInt(),
      itemCount: 0,
      generatedAt: meta['generatedAt'] as String?,
      movieBrowseRows: const [],
      tvBrowseRows: const [],
      musicBrowseRows: const [],
      musicVideoBrowseRows: const [],
      categoryCounts: categoryCounts,
    );
  }
  onProgress('Loading movies…', 0.18);
  final movieRaw = await client.libraryBrowse(
    category: 'movie',
    offset: 0,
    limit: 48,
  );
  onProgress('Loading TV shows…', 0.24);
  final tvRaw = await client.libraryBrowse(
    category: 'tv',
    offset: 0,
    limit: 48,
  );
  return ThinSplashBootstrap(
    catalogRevision: (meta['catalogRevision'] as num?)?.toInt(),
    itemCount: itemCount,
    generatedAt: meta['generatedAt'] as String?,
    movieBrowseRows: parseLibraryBrowseRows(movieRaw),
    tvBrowseRows: parseLibraryBrowseRows(tvRaw),
    categoryCounts: categoryCounts,
  );
}

Map<String, int> _parseCategoryCounts(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, int>{};
  raw.forEach((k, v) {
    final n = (v is num) ? v.toInt() : int.tryParse('$v');
    if (n != null) out['$k'] = n;
  });
  return out;
}

/// Poster samples for Home hub collection tiles (music, music_video, …).
Future<List<Map<String, dynamic>>> fetchCatalogCollageSamples(
  HomeCinemaClient client,
  String category, {
  int limit = 4,
}) async {
  try {
    final raw = await client.libraryCatalogCollageSamples(
      category: category,
      limit: limit,
    );
    final items = raw['items'];
    if (items is! List) return const [];
    return items
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  } catch (_) {
    return const [];
  }
}

/// Loads the server catalog for splash without triggering a blocking full rebuild
/// when a disk snapshot exists. Falls back to [libraryCatalog] with live status
/// polling only when necessary.
Future<Map<String, dynamic>?> fetchSplashCatalog(
  HomeCinemaClient client, {
  required void Function(String label, double fraction) onProgress,
}) async {
  const pageSize = 2000;
  const pageTimeout = Duration(seconds: 90);

  // 1. Paged read from server on-disk snapshot (no getOrBuildCatalog rebuild).
  try {
    final meta = await client.libraryCatalogMeta();
    if (meta['ok'] == true) {
      final total = (meta['itemCount'] as num?)?.toInt() ?? 0;
      if (total > 0) {
        final paged = await _fetchCatalogPages(
          client,
          totalHint: total,
          pageSize: pageSize,
          pageTimeout: pageTimeout,
          onProgress: onProgress,
        );
        if (paged != null) return paged;
      }
    }
  } catch (_) {
    /* try other paths */
  }

  // 2. Single disk-only snapshot (still avoids rebuild; fine for smaller libraries).
  try {
    onProgress('Fetching catalog…', 0.10);
    await Future<void>.delayed(Duration.zero);
    final raw = await client.libraryCatalog(
      diskOnly: true,
      requestTimeout: const Duration(seconds: 90),
    );
    final items = raw['items'];
    if (items is List && items.isNotEmpty) {
      return raw;
    }
  } catch (_) {
    /* fall through */
  }

  // 3. Last resort — may queue a full NAS scan; keep splash alive with status polls.
  return _fetchCatalogWithBuildPoll(client, onProgress: onProgress);
}

Future<Map<String, dynamic>?> _fetchCatalogPages(
  HomeCinemaClient client, {
  required int totalHint,
  required int pageSize,
  required Duration pageTimeout,
  required void Function(String label, double fraction) onProgress,
}) async {
  final all = <Map<String, dynamic>>[];
  Map<String, dynamic>? header;
  var offset = 0;

  while (true) {
    final loaded = all.length;
    final total = totalHint > 0 ? totalHint : loaded + pageSize;
    onProgress(
      'Loading catalog ($loaded / $total)…',
      0.10 + 0.05 * (loaded / total.clamp(1, total)),
    );
    await Future<void>.delayed(Duration.zero);

    final page = await client.libraryCatalogPage(
      offset: offset,
      limit: pageSize,
      requestTimeout: pageTimeout,
    );
    if (page['ok'] != true) return null;
    header ??= page;

    final slice = page['items'];
    if (slice is! List || slice.isEmpty) break;

    for (final e in slice) {
      if (e is Map<String, dynamic>) {
        all.add(e);
      } else if (e is Map) {
        all.add(Map<String, dynamic>.from(e));
      }
    }

    final totalItems = (page['totalItems'] as num?)?.toInt() ?? totalHint;
    if (page['hasMore'] != true || all.length >= totalItems) break;
    offset = all.length;
  }

  if (all.isEmpty || header == null) return null;

  return {
    'version': header['version'] ?? 3,
    'catalogRevision': header['catalogRevision'],
    'generatedAt': header['generatedAt'],
    'itemCount': header['totalItems'] ?? header['itemCount'] ?? all.length,
    'items': all,
    if (header['scanWarnings'] is List) 'scanWarnings': header['scanWarnings'],
  };
}

Future<Map<String, dynamic>?> _fetchCatalogWithBuildPoll(
  HomeCinemaClient client, {
  required void Function(String label, double fraction) onProgress,
}) async {
  Timer? pollTimer;
  try {
    onProgress('Building library index…', 0.11);
    pollTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      try {
        final st = await client.libraryCatalogStatus();
        if (st['running'] == true) {
          onProgress(_catalogStatusLabel(st), 0.12);
        }
      } catch (_) {
        /* ignore poll errors */
      }
    });

    final raw = await client.libraryCatalog(
      refresh: false,
      requestTimeout: const Duration(minutes: 30),
    );
    final items = raw['items'];
    if (items is List && items.isNotEmpty) return raw;
    return null;
  } catch (_) {
    return null;
  } finally {
    pollTimer?.cancel();
  }
}

String _catalogStatusLabel(Map<String, dynamic> st) {
  final phase = '${st['phase'] ?? ''}'.trim();
  final discovered = st['discoveredCount'];
  final enriched = st['enrichedCount'];
  final total = st['totalToEnrich'];
  switch (phase) {
    case 'discover':
      if (discovered is num) {
        return 'Scanning library… (${discovered.toInt()} files found)';
      }
      return 'Scanning library…';
    case 'enrich':
    case 'enriching':
      if (enriched is num && total is num && total.toInt() > 0) {
        return 'Enriching metadata… (${enriched.toInt()} / ${total.toInt()})';
      }
      return 'Enriching metadata…';
    case 'write':
      return 'Saving catalog…';
    case 'resolveRoots':
      return 'Connecting to library…';
    default:
      if (phase.isNotEmpty) return 'Building library ($phase)…';
      return 'Building library index…';
  }
}
