import 'dart:async';

import '../api/homecinema_client.dart';
import '../catalog/artwork_catalog.dart';
import '../catalog/catalog_session_cache.dart';
import '../storage/poster_disk_cache.dart';
import '../theme/app_typography.dart';
import 'library_catalog_fetch.dart';

/// Thrown when splash artwork warmup cannot complete.
class ArtworkWarmupException implements Exception {
  ArtworkWarmupException(this.stats, {this.partialResult});

  final ArtworkWarmupStats stats;

  /// Catalog + browse rows built before warmup failed; usable for "Continue anyway".
  final LibraryBootstrapResult? partialResult;

  @override
  String toString() =>
      'Artwork warmup incomplete: ${stats.failed} failed of ${stats.total}';
}

/// Progress during [LibraryBootstrap.run].
class LibraryBootstrapProgress {
  const LibraryBootstrapProgress({
    required this.fraction,
    required this.label,
    this.artworkDone,
    this.artworkFailed,
    this.artworkTotal,
  });

  final double fraction;
  final String label;
  final int? artworkDone;
  final int? artworkFailed;
  final int? artworkTotal;
}

typedef LibraryBootstrapProgressCallback = void Function(
  LibraryBootstrapProgress progress,
);

/// Output shared by splash gate and [LibraryHomeScreen].
class LibraryBootstrapResult {
  const LibraryBootstrapResult({
    required this.catalogItems,
    required this.movieBrowseRows,
    required this.tvBrowseRows,
    this.musicBrowseRows = const [],
    this.musicVideoBrowseRows = const [],
    this.catalogRevision,
    required this.serverReachable,
    required this.libraryRemoteEnabled,
    required this.localCatalogAvailable,
    this.artworkWarmupStats,
    this.categoryCounts = const {},
  });

  final List<Map<String, dynamic>> catalogItems;
  final List<Map<String, dynamic>> movieBrowseRows;
  final List<Map<String, dynamic>> tvBrowseRows;
  final List<Map<String, dynamic>> musicBrowseRows;
  final List<Map<String, dynamic>> musicVideoBrowseRows;
  final int? catalogRevision;

  /// Server per-category item counts (movie, tv, music, music_video, …).
  final Map<String, int> categoryCounts;
  final bool serverReachable;
  final bool libraryRemoteEnabled;
  final bool localCatalogAvailable;
  final ArtworkWarmupStats? artworkWarmupStats;

  bool get hasUsableLibrary =>
      serverReachable && libraryRemoteEnabled && (catalogRevision != null || catalogItems.isNotEmpty);
}

/// Splash-time catalog hydration, browse grouping, and full artwork warmup.
class LibraryBootstrap {
  LibraryBootstrap._();

  static const _minSplashVisible = Duration(milliseconds: 300);

  /// Parallel poster fetches during splash. Override:
  /// `--dart-define=HOME_CINEMA_SPLASH_ARTWORK_CONCURRENCY=8`
  static int splashArtworkConcurrency(HomeCinemaClient client) {
    const overrideRaw =
        String.fromEnvironment('HOME_CINEMA_SPLASH_ARTWORK_CONCURRENCY');
    if (overrideRaw.isNotEmpty) {
      final n = int.tryParse(overrideRaw);
      if (n != null) return n.clamp(1, 12);
    }
    // LAN remote: above background prefetch default; below server blocking cap (12).
    final base = client.posterPrefetchConcurrencyDefault();
    return (base < 6 ? 6 : base).clamp(1, 8);
  }

  static Future<LibraryBootstrapResult> run({
    required HomeCinemaClient client,
    LibraryBootstrapProgressCallback? onProgress,
    bool Function()? shouldContinue,
  }) async {
    final started = DateTime.now();
    void report(
      double fraction,
      String label, {
      int? artworkDone,
      int? artworkFailed,
      int? artworkTotal,
    }) {
      onProgress?.call(
        LibraryBootstrapProgress(
          fraction: fraction.clamp(0.0, 1.0),
          label: label,
          artworkDone: artworkDone,
          artworkFailed: artworkFailed,
          artworkTotal: artworkTotal,
        ),
      );
    }

    report(0.0, 'Loading fonts…');
    await preloadHomeCinemaFonts();
    if (shouldContinue != null && !shouldContinue()) {
      return _emptyResult();
    }

    report(0.05, 'Loading library…');
    await Future<void>.delayed(Duration.zero);

    var serverReachable = false;
    var libraryRemoteEnabled = false;
    CatalogSessionCache.instance.bindApiBase(client.base);

    final healthFuture = client.health().timeout(const Duration(seconds: 8)).then(
      (h) {
        serverReachable = true;
        final sm = h['library'];
        libraryRemoteEnabled = sm is Map && sm['enabled'] == true;
      },
      onError: (_) {
        serverReachable = false;
        libraryRemoteEnabled = false;
      },
    );

    final deleteFuture = CatalogSessionCache.deleteDiskSnapshots();
    // Large poster dirs must not block splash (legacy sync scan froze at ~5%).
    unawaited(PosterDiskCache.cleanupLegacyPosterFiles());

    await Future.wait([healthFuture, deleteFuture]);
    if (shouldContinue != null && !shouldContinue()) {
      return _emptyResult();
    }

    report(0.10, 'Connecting to library…');
    await Future<void>.delayed(Duration.zero);

    ThinSplashBootstrap? thin;
    var sessionCatalogAvailable = false;
    if (serverReachable &&
        libraryRemoteEnabled &&
        (shouldContinue == null || shouldContinue())) {
      thin = await fetchThinSplashBootstrap(
        client,
        onProgress: (label, fraction) {
          report(fraction, label);
        },
      );
      if (thin != null && thin.itemCount > 0) {
        sessionCatalogAvailable = true;
      }
    }

    if (shouldContinue != null && !shouldContinue()) {
      return _emptyResult(
        serverReachable: serverReachable,
        libraryRemoteEnabled: libraryRemoteEnabled,
        sessionCatalogAvailable: sessionCatalogAvailable,
      );
    }

    final catalogItems = <Map<String, dynamic>>[];
    final movieBrowseRows = thin?.movieBrowseRows ?? const [];
    final tvBrowseRows = thin?.tvBrowseRows ?? const [];
    final musicBrowseRows = thin?.musicBrowseRows ?? const [];
    final musicVideoBrowseRows = thin?.musicVideoBrowseRows ?? const [];
    final catalogRevision = thin?.catalogRevision;

    final elapsed = DateTime.now().difference(started);
    if (elapsed < _minSplashVisible) {
      await Future<void>.delayed(_minSplashVisible - elapsed);
    }

    report(1.0, 'Ready');
    return LibraryBootstrapResult(
      catalogItems: catalogItems,
      movieBrowseRows: movieBrowseRows,
      tvBrowseRows: tvBrowseRows,
      musicBrowseRows: musicBrowseRows,
      musicVideoBrowseRows: musicVideoBrowseRows,
      catalogRevision: catalogRevision,
      serverReachable: serverReachable,
      libraryRemoteEnabled: libraryRemoteEnabled,
      localCatalogAvailable: sessionCatalogAvailable,
      categoryCounts: thin?.categoryCounts ?? const {},
    );
  }

  static LibraryBootstrapResult _emptyResult({
    bool serverReachable = false,
    bool libraryRemoteEnabled = false,
    bool sessionCatalogAvailable = false,
  }) {
    return LibraryBootstrapResult(
      catalogItems: const [],
      movieBrowseRows: const [],
      tvBrowseRows: const [],
      serverReachable: serverReachable,
      libraryRemoteEnabled: libraryRemoteEnabled,
      localCatalogAvailable: sessionCatalogAvailable,
    );
  }
}
