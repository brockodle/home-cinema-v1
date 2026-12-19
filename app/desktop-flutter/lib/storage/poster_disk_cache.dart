import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../api/homecinema_client.dart';
import '../catalog/artwork_catalog.dart';
import '../catalog/catalog_poster_uri.dart';

/// Soft cap for the thin server-byte poster LRU (no client re-encode).
const int kPosterDiskCacheMaxBytes = 256 * 1024 * 1024;

typedef PosterPrefetchContinue = bool Function();
typedef PosterPrefetchProgressCallback = void Function(int done, int total);

/// Worker count for [PosterDiskCache.prefetchForCatalog]: bump when most jobs hit
/// the local poster API (keys + same-origin `/api/library/poster/` URLs).
int effectivePosterPrefetchConcurrency({
  required int baseConcurrency,
  required int keyJobCount,
  required int urlJobCount,
  required int sameOriginPosterUrlCount,
}) {
  final base = baseConcurrency.clamp(1, 10);
  final total = keyJobCount + urlJobCount;
  if (total <= 0) return base;
  final sameOriginish = keyJobCount + sameOriginPosterUrlCount;
  if (sameOriginish * 2 >= total) {
    return (base + 2).clamp(1, 10);
  }
  return base;
}

/// Cached artwork file name pattern (matches server poster cache keys).
final RegExp posterLocalKeyPattern = RegExp(
  r'^[a-f0-9]{64}\.(jpg|jpeg|png|webp)$',
  caseSensitive: false,
);

/// Copies poster bytes to app support so grids work when the API host is down.
class PosterDiskCache {
  PosterDiskCache._();
  static final PosterDiskCache instance = PosterDiskCache._();

  /// Bumped when new poster bytes land on disk (throttled — prefer [revisionForArtwork]).
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  final Map<String, ValueNotifier<int>> _artworkRevisions = {};
  Timer? _globalRevisionTimer;

  Directory? _dir;
  bool _invalidCachePurgeStarted = false;

  String _artworkRevisionKey({String? localKey, String? uri}) {
    final k = localKey?.trim();
    if (k != null && posterLocalKeyPattern.hasMatch(k)) return 'k:$k';
    if (uri != null && uri.isNotEmpty) return 'u:$uri';
    return '';
  }

  /// Per-poster notifier so prefetch completion does not rebuild every grid tile.
  ValueListenable<int> revisionForArtwork({String? localKey, String? fetchUri}) {
    final key = _artworkRevisionKey(localKey: localKey, uri: fetchUri);
    if (key.isEmpty) return revision;
    return _artworkRevisions.putIfAbsent(key, () => ValueNotifier<int>(0));
  }

  void _bumpArtworkRevision({String? localKey, String? uri}) {
    final key = _artworkRevisionKey(localKey: localKey, uri: uri);
    if (key.isNotEmpty) {
      final n = _artworkRevisions.putIfAbsent(key, () => ValueNotifier<int>(0));
      n.value++;
      return;
    }
    _scheduleGlobalRevisionBump();
  }

  void _scheduleGlobalRevisionBump() {
    if (_globalRevisionTimer?.isActive == true) return;
    _globalRevisionTimer = Timer(const Duration(milliseconds: 250), () {
      revision.value++;
    });
  }

  Future<void> prepare() async {
    if (_dir != null) {
      _startInvalidCachePurgeIfNeeded();
      return;
    }
    final sup = await getApplicationSupportDirectory();
    _dir = Directory('${sup.path}/posters');
    await _dir!.create(recursive: true);
    _startInvalidCachePurgeIfNeeded();
  }

  void _startInvalidCachePurgeIfNeeded() {
    if (_invalidCachePurgeStarted) return;
    _invalidCachePurgeStarted = true;
    unawaited(_purgeInvalidOptimizedFiles());
  }

  /// Deletes `.webp` blobs that are not real WebP (e.g. PNG bytes from a failed encode).
  Future<void> _purgeInvalidOptimizedFiles() async {
    final dir = _dir;
    if (dir == null) return;
    var scanned = 0;
    await for (final ent in dir.list()) {
      if (ent is! File) continue;
      final name = ent.uri.pathSegments.last.toLowerCase();
      if (!name.endsWith('.webp')) continue;
      if (!_fileLooksLikeImage(ent)) {
        try {
          await ent.delete();
        } catch (_) {}
      }
      scanned++;
      if (scanned % 200 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
  }

  String _hash(String uri) => sha256.convert(utf8.encode(uri)).toString();

  static String webpFileNameForLocalKey(String key) {
    final k = key.trim();
    final m = RegExp(
      r'^([a-f0-9]{64})\.(jpg|jpeg|png|webp)$',
      caseSensitive: false,
    ).firstMatch(k);
    if (m != null) return '${m.group(1)}.webp';
    return k.endsWith('.webp') ? k : '$k.webp';
  }

  static String optimizedPngFileNameForLocalKey(String key) {
    final k = key.trim();
    final m = RegExp(
      r'^([a-f0-9]{64})\.(jpg|jpeg|png|webp)$',
      caseSensitive: false,
    ).firstMatch(k);
    if (m != null) return '${m.group(1)}.png';
    return k.endsWith('.png') ? k : '$k.png';
  }

  static String _pngFileNameForUri(String uri) => '${_hashStatic(uri)}.png';

  static String _hashStatic(String uri) =>
      sha256.convert(utf8.encode(uri)).toString();

  static bool isWebPBytes(List<int> bytes) {
    if (bytes.length < 12) return false;
    return bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;
  }

  static bool isPngBytes(List<int> bytes) {
    if (bytes.length < 8) return false;
    return bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47;
  }

  static bool isJpegBytes(List<int> bytes) {
    if (bytes.length < 3) return false;
    return bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
  }

  bool _fileLooksLikeImage(File file) {
    try {
      if (!file.existsSync() || file.lengthSync() < 32) return false;
      final raf = file.openSync();
      final head = raf.readSync(12);
      raf.closeSync();
      return isWebPBytes(head) || isPngBytes(head) || isJpegBytes(head);
    } catch (_) {
      return false;
    }
  }

  /// Removes undecodable optimized cache entries so the next prefetch can retry.
  Future<void> invalidateCorruptArtwork({String? localKey, String? fetchUri}) async {
    await prepare();
    final root = _dir;
    if (root == null) return;
    final k = localKey?.trim();
    if (k != null && posterLocalKeyPattern.hasMatch(k)) {
      for (final name in [
        webpFileNameForLocalKey(k),
        optimizedPngFileNameForLocalKey(k),
        k,
      ]) {
        final f = File('${root.path}/$name');
        if (f.existsSync()) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
      _bumpArtworkRevision(localKey: k, uri: fetchUri);
    }
    final uri = fetchUri?.trim();
    if (uri != null && uri.isNotEmpty) {
      for (final f in [
        _fileForWebpUri(uri),
        File('${root.path}/${_pngFileNameForUri(uri)}'),
        _fileForUri(uri),
      ]) {
        if (f.existsSync()) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
      _bumpArtworkRevision(localKey: localKey, uri: uri);
    }
  }

  String _webpFileNameForUri(String uri) => '${_hash(uri)}.webp';

  File _fileForUri(String uri) => File('${_dir!.path}/${_hash(uri)}.bin');

  File _fileForWebpUri(String uri) =>
      File('${_dir!.path}/${_webpFileNameForUri(uri)}');

  File _fileForKey(String key) => File('${_dir!.path}/$key');

  /// After [prepare], returns optimized WebP for [posterLocalKey], or null.
  File? localFileForKey(String? key) {
    if (key == null || !posterLocalKeyPattern.hasMatch(key.trim())) return null;
    final root = _dir;
    if (root == null) return null;
    final k = key.trim();
    final webp = _fileForKey(webpFileNameForLocalKey(k));
    if (webp.existsSync() && _fileLooksLikeImage(webp)) return webp;
    if (webp.existsSync()) {
      try {
        webp.deleteSync();
      } catch (_) {}
    }
    final optimizedPng = _fileForKey(optimizedPngFileNameForLocalKey(k));
    if (optimizedPng.existsSync() && _fileLooksLikeImage(optimizedPng)) {
      return optimizedPng;
    }
    final legacy = _fileForKey(k);
    return legacy.existsSync() && _fileLooksLikeImage(legacy) ? legacy : null;
  }

  /// After [prepare], returns a file that exists on disk, or null.
  File? localFileIfExists(String uri) {
    final root = _dir;
    if (root == null) return null;
    final webp = _fileForWebpUri(uri);
    if (webp.existsSync() && _fileLooksLikeImage(webp)) return webp;
    if (webp.existsSync()) {
      try {
        webp.deleteSync();
      } catch (_) {}
    }
    final png = File('${root.path}/${_pngFileNameForUri(uri)}');
    if (png.existsSync() && _fileLooksLikeImage(png)) return png;
    final f = _fileForUri(uri);
    return f.existsSync() && _fileLooksLikeImage(f) ? f : null;
  }

  /// Best on-disk file for catalog artwork: stable [localKey] first, legacy URI hash.
  File? localFileForArtwork({String? localKey, String? fetchUri}) {
    final byKey = localFileForKey(localKey);
    if (byKey != null) return byKey;
    if (fetchUri != null && fetchUri.isNotEmpty) {
      return localFileIfExists(fetchUri);
    }
    return null;
  }

  /// One-shot purge of the old client re-encode tree, then thin LRU only.
  /// Marker file `.cache_v2` means the wipe already ran for this support dir.
  static Future<void> cleanupLegacyPosterFiles() async {
    await instance.prepare();
    final dir = instance._dir;
    if (dir == null) return;
    final marker = File('${dir.path}/.cache_v2');
    if (await marker.exists()) {
      await instance._enforceLruCap();
      return;
    }
    var scanned = 0;
    await for (final ent in dir.list()) {
      if (ent is! File) continue;
      final name = ent.uri.pathSegments.last;
      if (name == '.cache_v2') continue;
      try {
        await ent.delete();
      } catch (_) {
        /* best-effort */
      }
      scanned++;
      if (scanned % 200 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    try {
      await marker.writeAsString('server-webp-lru\n', flush: true);
    } catch (_) {
      /* best-effort */
    }
  }

  /// Persist server poster bytes as-is (no client WebP re-encode).
  Future<bool> _persistRawServerBytes({
    required List<int> rawBytes,
    String? localKey,
    String? uri,
  }) async {
    if (rawBytes.length < 32) return false;
    final writeAsWebp = isWebPBytes(rawBytes);
    final writeAsPng = isPngBytes(rawBytes);
    late final File out;
    final legacyFiles = <File>[];
    if (localKey != null && posterLocalKeyPattern.hasMatch(localKey.trim())) {
      final k = localKey.trim();
      if (writeAsWebp) {
        out = _fileForKey(webpFileNameForLocalKey(k));
      } else if (writeAsPng) {
        out = _fileForKey(optimizedPngFileNameForLocalKey(k));
      } else {
        out = _fileForKey(k);
      }
      legacyFiles.add(_fileForKey(k));
      legacyFiles.add(_fileForKey(webpFileNameForLocalKey(k)));
      legacyFiles.add(_fileForKey(optimizedPngFileNameForLocalKey(k)));
    } else if (uri != null && uri.isNotEmpty) {
      if (writeAsWebp) {
        out = _fileForWebpUri(uri);
      } else if (writeAsPng) {
        out = File('${_dir!.path}/${_pngFileNameForUri(uri)}');
      } else {
        out = _fileForUri(uri);
      }
      legacyFiles.add(_fileForUri(uri));
      legacyFiles.add(_fileForWebpUri(uri));
    } else {
      return false;
    }

    await out.writeAsBytes(rawBytes, flush: true);
    try {
      if (!await out.exists() || await out.length() < 32) return false;
    } catch (_) {
      return false;
    }
    if (!_fileLooksLikeImage(out)) {
      try {
        await out.delete();
      } catch (_) {}
      return false;
    }
    for (final legacy in legacyFiles) {
      if (legacy.path == out.path) continue;
      try {
        if (await legacy.exists()) await legacy.delete();
      } catch (_) {
        /* best-effort */
      }
    }
    _bumpArtworkRevision(localKey: localKey, uri: uri);
    unawaited(_enforceLruCap());
    return true;
  }

  Future<void> _enforceLruCap({
    int maxBytes = kPosterDiskCacheMaxBytes,
  }) async {
    final dir = _dir;
    if (dir == null) return;
    final files = <File>[];
    var total = 0;
    await for (final ent in dir.list()) {
      if (ent is! File) continue;
      final name = ent.uri.pathSegments.last;
      if (name.startsWith('.')) continue;
      files.add(ent);
      try {
        total += await ent.length();
      } catch (_) {
        /* ignore */
      }
    }
    if (total <= maxBytes) return;
    files.sort((a, b) {
      try {
        return a.statSync().modified.compareTo(b.statSync().modified);
      } catch (_) {
        return 0;
      }
    });
    var scanned = 0;
    for (final f in files) {
      if (total <= maxBytes) break;
      try {
        final len = await f.length();
        await f.delete();
        total -= len;
      } catch (_) {
        /* best-effort */
      }
      scanned++;
      if (scanned % 50 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
  }

  static bool verifyArtworkOnDisk({String? localKey, String? fetchUri}) {
    final f = instance.localFileForArtwork(
      localKey: localKey,
      fetchUri: fetchUri,
    );
    if (f == null) return false;
    try {
      return f.existsSync() && f.lengthSync() >= 32;
    } catch (_) {
      return false;
    }
  }

  /// Fetch a single [ArtworkJob]; returns true when bytes are on disk afterward.
  Future<bool> prefetchJob(
    HomeCinemaClient client,
    ArtworkJob job, {
    PosterPrefetchContinue? shouldContinue,
  }) async {
    if (shouldContinue != null && !shouldContinue()) return false;
    if (job.isKeyJob) {
      return prefetchKeyWithResult(
        job.localKey!,
        apiBase: client.base,
        apiClient: client,
        shouldContinue: shouldContinue,
        targetMaxPx: job.targetMaxPx,
      );
    }
    final uri = job.fetchUri;
    if (uri == null || uri.isEmpty) return false;
    return prefetchUriWithResult(
      uri,
      apiClient: client,
      shouldContinue: shouldContinue,
      targetMaxPx: job.targetMaxPx,
    );
  }

  /// Deduped artwork warmup with honest success/failure stats.
  Future<ArtworkWarmupStats> prefetchJobs(
    HomeCinemaClient client,
    List<ArtworkJob> jobs, {
    int concurrency = 8,
    PosterPrefetchContinue? shouldContinue,
    void Function(int done, int failed, int total)? onProgress,
  }) async {
    await prepare();
    if (jobs.isEmpty) {
      return const ArtworkWarmupStats(
        total: 0,
        skipped: 0,
        succeeded: 0,
        failed: 0,
      );
    }
    if (shouldContinue != null && !shouldContinue()) {
      return ArtworkWarmupStats(
        total: jobs.length,
        skipped: 0,
        succeeded: 0,
        failed: jobs.length,
      );
    }

    var skipped = 0;
    var succeeded = 0;
    var failed = 0;
    var done = 0;
    final total = jobs.length;
    var next = 0;

    void report() {
      onProgress?.call(done, failed, total);
    }

    Future<void> worker() async {
      for (;;) {
        if (shouldContinue != null && !shouldContinue()) return;
        final idx = next++;
        if (idx >= jobs.length) break;
        final job = jobs[idx];
        if (!job.isKeyJob &&
            (job.fetchUri == null || job.fetchUri!.trim().isEmpty)) {
          skipped++;
          done++;
          report();
          continue;
        }
        final already = verifyArtworkOnDisk(
          localKey: job.localKey,
          fetchUri: job.fetchUri,
        );
        if (already) {
          skipped++;
          done++;
          report();
          continue;
        }
        var ok = false;
        for (var attempt = 0; attempt < 2 && !ok; attempt++) {
          ok = await prefetchJob(client, job, shouldContinue: shouldContinue);
        }
        if (ok || verifyArtworkOnDisk(
              localKey: job.localKey,
              fetchUri: job.fetchUri,
            )) {
          succeeded++;
        } else {
          failed++;
        }
        done++;
        report();
      }
    }

    final workers = concurrency.clamp(1, 10);
    await Future.wait(List.generate(workers, (_) => worker()));

    return ArtworkWarmupStats(
      total: total,
      skipped: skipped,
      succeeded: succeeded,
      failed: failed,
    );
  }

  Future<bool> prefetchKeyWithResult(
    String key, {
    required String apiBase,
    HomeCinemaClient? apiClient,
    PosterPrefetchContinue? shouldContinue,
    int targetMaxPx = ArtworkTier.gridPoster,
  }) async {
    await prefetchKey(
      key,
      apiBase: apiBase,
      apiClient: apiClient,
      shouldContinue: shouldContinue,
      targetMaxPx: targetMaxPx,
    );
    return verifyArtworkOnDisk(localKey: key);
  }

  Future<bool> prefetchUriWithResult(
    String uri, {
    String? alsoSaveAsKey,
    HomeCinemaClient? apiClient,
    PosterPrefetchContinue? shouldContinue,
    int targetMaxPx = ArtworkTier.gridPoster,
  }) async {
    await prefetchUri(
      uri,
      alsoSaveAsKey: alsoSaveAsKey,
      apiClient: apiClient,
      shouldContinue: shouldContinue,
      targetMaxPx: targetMaxPx,
    );
    return verifyArtworkOnDisk(localKey: alsoSaveAsKey, fetchUri: uri);
  }

  Future<void> prefetchKey(
    String key, {
    required String apiBase,
    HomeCinemaClient? apiClient,
    PosterPrefetchContinue? shouldContinue,
    int targetMaxPx = ArtworkTier.gridPoster,
  }) async {
    if (shouldContinue != null && !shouldContinue()) return;
    final k = key.trim();
    if (!posterLocalKeyPattern.hasMatch(k)) return;
    await prepare();
    if (localFileForKey(k) != null) return;
    if (shouldContinue != null && !shouldContinue()) return;
    final b = apiBase.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse(
      '$b/api/library/poster/${Uri.encodeComponent(k)}',
    );
    List<int>? bytes;
    if (apiClient != null) {
      bytes = await apiClient.readHttpBytes(uri);
    } else {
      try {
        final r = await http.get(uri).timeout(const Duration(seconds: 45));
        bytes =
            r.statusCode >= 200 && r.statusCode < 300 ? r.bodyBytes : null;
      } catch (_) {
        bytes = null;
      }
    }
    if (shouldContinue != null && !shouldContinue()) return;
    if (bytes == null || bytes.length < 32) return;
    await _persistRawServerBytes(
      rawBytes: bytes,
      localKey: k,
    );
  }

  Future<void> prefetchUri(
    String uri, {
    String? alsoSaveAsKey,
    HomeCinemaClient? apiClient,
    PosterPrefetchContinue? shouldContinue,
    int targetMaxPx = ArtworkTier.gridPoster,
  }) async {
    if (shouldContinue != null && !shouldContinue()) return;
    await prepare();
    if (!uri.startsWith('http://') && !uri.startsWith('https://')) return;
    final existing = localFileIfExists(uri);
    if (existing != null) {
      if (alsoSaveAsKey != null &&
          posterLocalKeyPattern.hasMatch(alsoSaveAsKey.trim()) &&
          localFileForKey(alsoSaveAsKey.trim()) == null) {
        final bytes = await existing.readAsBytes();
        final targetName = isWebPBytes(bytes)
            ? webpFileNameForLocalKey(alsoSaveAsKey.trim())
            : optimizedPngFileNameForLocalKey(alsoSaveAsKey.trim());
        await _fileForKey(targetName).writeAsBytes(bytes, flush: true);
        _bumpArtworkRevision(localKey: alsoSaveAsKey, uri: uri);
      }
      return;
    }
    if (shouldContinue != null && !shouldContinue()) return;
    final parsed = Uri.parse(uri);
    List<int>? bytes;
    if (apiClient != null && apiClient.uriLooksSameOrigin(uri)) {
      bytes = await apiClient.readHttpBytes(parsed);
    } else {
      try {
        final r = await http.get(parsed).timeout(const Duration(seconds: 45));
        bytes =
            r.statusCode >= 200 && r.statusCode < 300 ? r.bodyBytes : null;
      } catch (_) {
        bytes = null;
      }
    }
    if (shouldContinue != null && !shouldContinue()) return;
    if (bytes == null || bytes.length < 32) return;
    await _persistRawServerBytes(
      rawBytes: bytes,
      localKey: alsoSaveAsKey,
      uri: uri,
    );
  }

  /// Dedupes keys and URLs; low default concurrency so poster API stay ahead of playback.
  Future<void> prefetchForCatalog(
    HomeCinemaClient client,
    List<Map<String, dynamic>> items, {
    int concurrency = 2,
    PosterPrefetchContinue? shouldContinue,
    PosterPrefetchProgressCallback? onJobCompleted,
  }) async {
    await prepare();
    if (shouldContinue != null && !shouldContinue()) return;

    final keys = <String>{};
    final keyTargets = <String, int>{};
    final urlJobs = <({String uri, String? key, int targetMaxPx})>[];

    int targetForItem(Map<String, dynamic> item) {
      final c = '${item['category'] ?? ''}'.toLowerCase();
      return c == 'movie'
          ? ArtworkTier.movieGridPoster
          : ArtworkTier.gridPoster;
    }

    void addKey(String? k, {required int targetMaxPx}) {
      if (k == null) return;
      final t = k.trim();
      if (!posterLocalKeyPattern.hasMatch(t)) return;
      keys.add(t);
      final prev = keyTargets[t];
      if (prev == null || targetMaxPx > prev) {
        keyTargets[t] = targetMaxPx;
      }
    }

    for (final i in items) {
      final tier = targetForItem(i);
      addKey(i['posterLocalKey'] is String ? i['posterLocalKey'] as String : null,
          targetMaxPx: tier);
      addKey(i['artistPortraitLocalKey'] is String
          ? i['artistPortraitLocalKey'] as String
          : null, targetMaxPx: ArtworkTier.castThumb);
      addKey(i['logoLocalKey'] is String ? i['logoLocalKey'] as String : null,
          targetMaxPx: ArtworkTier.logo);
      addKey(i['episodeStillLocalKey'] is String
          ? i['episodeStillLocalKey'] as String
          : null, targetMaxPx: ArtworkTier.episodeStill);
      addKey(i['backdropLocalKey'] is String ? i['backdropLocalKey'] as String : null,
          targetMaxPx: ArtworkTier.detailHero);
      final sp = i['seasonPosters'];
      if (sp is List) {
        for (final e in sp) {
          if (e is Map) {
            addKey(e['posterLocalKey'] is String ? e['posterLocalKey'] as String : null,
                targetMaxPx: ArtworkTier.gridPoster);
          }
        }
      }
      final cast = i['topCast'];
      if (cast is List) {
        for (final e in cast) {
          if (e is Map) {
            addKey(e['profileLocalKey'] is String ? e['profileLocalKey'] as String : null,
                targetMaxPx: ArtworkTier.castThumb);
          }
        }
      }

      final uris = catalogPosterFetchUris(client, i);
      final lk = i['posterLocalKey'] is String ? i['posterLocalKey'] as String : null;
      for (final u in uris) {
        urlJobs.add((uri: u, key: lk, targetMaxPx: tier));
      }
    }

    final sameOriginPosterUrls = urlJobs
        .where((j) => client.posterUriIsSameOrigin(j.uri))
        .length;
    final workers = effectivePosterPrefetchConcurrency(
      baseConcurrency: concurrency,
      keyJobCount: keys.length,
      urlJobCount: urlJobs.length,
      sameOriginPosterUrlCount: sameOriginPosterUrls,
    );

    final keyList = keys.toList();
    var nextKey = 0;
    var nextUrl = 0;
    final totalJobs = keyList.length + urlJobs.length;
    var completedJobs = 0;

    void reportJobDone() {
      completedJobs++;
      onJobCompleted?.call(completedJobs, totalJobs);
    }

    Future<void> worker() async {
      for (;;) {
        if (shouldContinue != null && !shouldContinue()) return;
        final doKey = nextKey < keyList.length;
        if (doKey) {
          final idx = nextKey++;
          try {
            await prefetchKey(
              keyList[idx],
              apiBase: client.base,
              apiClient: client,
              shouldContinue: shouldContinue,
              targetMaxPx:
                  keyTargets[keyList[idx]] ?? ArtworkTier.gridPoster,
            );
          } catch (_) {
            /* offline or bad row */
          }
          reportJobDone();
          continue;
        }
        final uidx = nextUrl++;
        if (uidx >= urlJobs.length) break;
        final job = urlJobs[uidx];
        try {
          await prefetchUri(
            job.uri,
            alsoSaveAsKey: job.key,
            apiClient: client,
            shouldContinue: shouldContinue,
            targetMaxPx: job.targetMaxPx,
          );
        } catch (_) {
          /* offline or bad row */
        }
        reportJobDone();
      }
    }

    await Future.wait(
      List.generate(workers, (_) => worker()),
    );
  }
}
