import '../api/homecinema_client.dart';
import '../storage/poster_disk_cache.dart';
import 'catalog_poster_uri.dart';
import 'library_browse_grouping.dart';

/// Display-tier max edge lengths (logical container × ~2 DPR × 1.15 margin).
abstract final class ArtworkTier {
  static const gridPoster = 480;
  /// Portrait movie tiles (~201×272 logical × 2 DPR).
  static const movieGridPoster = 720;
  static const castThumb = 120;
  static const episodeStill = 280;
  static const detailHero = 1280;
  static const logo = 512;
}

/// One deduplicated artwork fetch target (key file or remote URI).
class ArtworkJob {
  const ArtworkJob({
    required this.id,
    this.localKey,
    this.fetchUri,
    this.targetMaxPx = ArtworkTier.gridPoster,
  });

  final String id;
  final String? localKey;
  final String? fetchUri;
  final int targetMaxPx;

  bool get isKeyJob =>
      localKey != null && posterLocalKeyPattern.hasMatch(localKey!.trim());
}

/// Result of [PosterDiskCache.prefetchJobs].
class ArtworkWarmupStats {
  const ArtworkWarmupStats({
    required this.total,
    required this.skipped,
    required this.succeeded,
    required this.failed,
  });

  final int total;
  final int skipped;
  final int succeeded;
  final int failed;

  int get completed => skipped + succeeded + failed;

  bool get allSucceeded => failed == 0 && completed >= total;
}

abstract final class ArtworkCatalog {
  ArtworkCatalog._();

  static const gridMaxDecodePx = ArtworkTier.gridPoster;

  static List<ArtworkJob> enumerateSplashGridJobs({
    required HomeCinemaClient client,
    required List<Map<String, dynamic>> movieBrowseRows,
    required List<Map<String, dynamic>> tvBrowseRows,
  }) {
    final seen = <String>{};
    final jobs = <ArtworkJob>[];

    void addJob({
      String? localKey,
      String? fetchUri,
      int targetMaxPx = ArtworkTier.gridPoster,
    }) {
      final k = localKey?.trim();
      final u = fetchUri?.trim();
      if (k != null && posterLocalKeyPattern.hasMatch(k)) {
        final id = 'k:$k';
        if (seen.add(id)) {
          jobs.add(
            ArtworkJob(id: id, localKey: k, targetMaxPx: targetMaxPx),
          );
        }
        return;
      }
      if (u != null &&
          u.isNotEmpty &&
          (u.startsWith('http://') || u.startsWith('https://'))) {
        final id = 'u:$u';
        if (seen.add(id)) {
          jobs.add(
            ArtworkJob(id: id, fetchUri: u, targetMaxPx: targetMaxPx),
          );
        }
      }
    }

    void addPosterForRow(
      Map<String, dynamic> row, {
      int targetMaxPx = ArtworkTier.gridPoster,
    }) {
      addJob(
        localKey: row['posterLocalKey'] is String
            ? row['posterLocalKey'] as String
            : null,
        targetMaxPx: targetMaxPx,
      );
      for (final u in catalogPosterFetchUris(client, row)) {
        addJob(fetchUri: u, targetMaxPx: targetMaxPx);
      }
    }

    for (final row in movieBrowseRows) {
      addPosterForRow(row, targetMaxPx: ArtworkTier.movieGridPoster);
      for (final v in movieVariantsOf(row)) {
        addPosterForRow(v, targetMaxPx: ArtworkTier.movieGridPoster);
      }
    }
    for (final hub in tvBrowseRows) {
      addPosterForRow(hub);
    }
    return jobs;
  }

  static List<ArtworkJob> enumerateMovieTvJobs({
    required HomeCinemaClient client,
    required List<Map<String, dynamic>> catalogItems,
    required List<Map<String, dynamic>> movieBrowseRows,
    required List<Map<String, dynamic>> tvBrowseRows,
  }) {
    final seen = <String>{};
    final jobs = <ArtworkJob>[];

    void addJob({
      String? localKey,
      String? fetchUri,
      int targetMaxPx = ArtworkTier.gridPoster,
    }) {
      final k = localKey?.trim();
      final u = fetchUri?.trim();
      if (k != null && posterLocalKeyPattern.hasMatch(k)) {
        final id = 'k:$k';
        if (seen.add(id)) {
          jobs.add(
            ArtworkJob(id: id, localKey: k, targetMaxPx: targetMaxPx),
          );
        }
        return;
      }
      if (u != null &&
          u.isNotEmpty &&
          (u.startsWith('http://') || u.startsWith('https://'))) {
        final id = 'u:$u';
        if (seen.add(id)) {
          jobs.add(
            ArtworkJob(id: id, fetchUri: u, targetMaxPx: targetMaxPx),
          );
        }
      }
    }

    void addKey(String? key, {int targetMaxPx = ArtworkTier.gridPoster}) {
      if (key == null) return;
      addJob(localKey: key, targetMaxPx: targetMaxPx);
    }

    void addUri(String? uri, {int targetMaxPx = ArtworkTier.gridPoster}) {
      if (uri == null) return;
      addJob(fetchUri: uri, targetMaxPx: targetMaxPx);
    }

    void addPosterUrisForItem(
      Map<String, dynamic> item, {
      bool detailHero = false,
    }) {
      final category = '${item['category'] ?? ''}'.toLowerCase();
      final tier = detailHero
          ? ArtworkTier.detailHero
          : category == 'movie'
              ? ArtworkTier.movieGridPoster
              : ArtworkTier.gridPoster;
      addKey(
        item['posterLocalKey'] is String ? item['posterLocalKey'] as String : null,
        targetMaxPx: tier,
      );
      for (final u in catalogPosterFetchUris(client, item)) {
        if (detailHero && u.contains('image.tmdb.org')) {
          addUri(
            tmdbLargerImageUrl(u, size: 'w780') ?? u,
            targetMaxPx: ArtworkTier.detailHero,
          );
        } else {
          addUri(u, targetMaxPx: tier);
        }
      }
    }

    void addBackdropForItem(Map<String, dynamic> item) {
      addKey(
        item['backdropLocalKey'] is String
            ? item['backdropLocalKey'] as String
            : null,
        targetMaxPx: ArtworkTier.detailHero,
      );
      addUri(
        resolveCatalogHeroBackdropUri(client, item),
        targetMaxPx: ArtworkTier.detailHero,
      );
      addUri(
        resolveCatalogBackdropUri(client, item),
        targetMaxPx: ArtworkTier.detailHero,
      );
    }

    void addLogoForItem(Map<String, dynamic> item) {
      addKey(
        item['logoLocalKey'] is String ? item['logoLocalKey'] as String : null,
        targetMaxPx: ArtworkTier.logo,
      );
      addUri(
        resolveCatalogLogoUri(client, item),
        targetMaxPx: ArtworkTier.logo,
      );
    }

    void addStillForEpisode(Map<String, dynamic> episode) {
      addKey(
        episode['episodeStillLocalKey'] is String
            ? episode['episodeStillLocalKey'] as String
            : null,
        targetMaxPx: ArtworkTier.episodeStill,
      );
      addUri(
        resolveEpisodeStillHeroUri(client, episode),
        targetMaxPx: ArtworkTier.episodeStill,
      );
      addUri(
        resolveEpisodeStillUri(client, episode),
        targetMaxPx: ArtworkTier.episodeStill,
      );
    }

    void addCastProfiles(Map<String, dynamic> item) {
      final cast = item['topCast'];
      if (cast is! List) return;
      for (final e in cast) {
        if (e is! Map) continue;
        addKey(
          e['profileLocalKey'] is String ? e['profileLocalKey'] as String : null,
          targetMaxPx: ArtworkTier.castThumb,
        );
        final pu = e['profileUrl'];
        if (pu is String && isAllowedRemotePosterUrl(pu)) {
          addUri(pu, targetMaxPx: ArtworkTier.castThumb);
        }
      }
    }

    void addSeasonPosters(Map<String, dynamic> item) {
      final sp = item['seasonPosters'];
      if (sp is! List) return;
      for (final row in sp) {
        if (row is! Map) continue;
        final m = Map<String, dynamic>.from(row);
        addKey(
          m['posterLocalKey'] is String ? m['posterLocalKey'] as String : null,
          targetMaxPx: ArtworkTier.gridPoster,
        );
        addUri(
          resolveSeasonPosterRowUri(client, m),
          targetMaxPx: ArtworkTier.gridPoster,
        );
      }
    }

    void walkItem(Map<String, dynamic> item, {bool detailHero = false}) {
      addPosterUrisForItem(item, detailHero: detailHero);
      addBackdropForItem(item);
      addLogoForItem(item);
      addStillForEpisode(item);
      addCastProfiles(item);
      addSeasonPosters(item);
    }

    final movieTvItems = catalogItems.where((e) {
      final c = '${e['category']}'.toLowerCase();
      return c == 'movie' || c == 'tv';
    });

    for (final item in movieTvItems) {
      walkItem(item, detailHero: true);
    }

    for (final row in movieBrowseRows) {
      walkItem(row);
      for (final v in movieVariantsOf(row)) {
        walkItem(v, detailHero: true);
      }
    }

    for (final hub in tvBrowseRows) {
      walkItem(hub);
      final eps = hub['_tvHubEpisodes'];
      if (eps is List) {
        for (final e in eps) {
          if (e is Map<String, dynamic>) {
            walkItem(e, detailHero: true);
          } else if (e is Map) {
            walkItem(Map<String, dynamic>.from(e), detailHero: true);
          }
        }
      }
    }

    return jobs;
  }
}
