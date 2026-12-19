import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import 'cast_display.dart';
import 'translate_scope_menu.dart';
import 'text_language_heuristic.dart';

String translateSourceLabel(String? source) {
  switch (source) {
    case 'tmdb':
      return 'Translated to English (TMDB)';
    case 'google':
      return 'Translated to English (Google Translate)';
    case 'deepl':
      return 'Translated to English (DeepL)';
    case 'mixed':
      return 'Translated to English (TMDB + machine translation)';
    case 'none':
      return 'Already in English';
    default:
      return 'Translation complete';
  }
}

String translateCapabilitiesUnavailableMessage(Map<String, dynamic>? caps) {
  if (caps == null) {
    return 'Translation API unavailable — update Home Cinema server on the NAS.';
  }
  final err = '${caps['error'] ?? ''}';
  if (err == 'translate_api_unavailable' || caps['capsUnavailable'] == true) {
    return 'Translation API unavailable — rebuild and restart homecinema-server on the NAS.';
  }
  if (caps['ok'] != true) {
    return 'Translation API unavailable — update Home Cinema server on the NAS.';
  }
  return 'Translation scope not supported by the server.';
}

bool translateCapabilitiesAvailable(Map<String, dynamic>? caps) {
  if (caps == null || caps['ok'] != true) return false;
  final scopes = caps['scopes'];
  if (scopes is! List || scopes.isEmpty) return false;
  return true;
}

String translateErrorMessage(Object e) {
  if (e is StateError) {
    final msg = e.message.trim();
    if (msg == 'translation_save_timed_out') {
      return 'Saving translated metadata timed out — check the server catalog is not busy, then retry.';
    }
    if (msg == 'translation_timed_out') {
      return 'Translation timed out — try a smaller scope (season or episode).';
    }
    if (msg.isNotEmpty) return msg;
  }
  if (e is HomeCinemaHttpException) {
    if (e.statusCode == 404) {
      try {
        final j = jsonDecode(e.body);
        if (j is Map) {
          final err = '${j['error'] ?? ''}';
          final msg = '${j['message'] ?? ''}'.trim();
          if (err == 'path_not_in_catalog' || err == 'not_found') {
            return msg.isNotEmpty
                ? msg
                : 'Episode not found in server catalog — syncing library, then retry.';
          }
        }
      } catch (_) {
        /* fall through */
      }
      return 'Translation API not found (404) — update Home Cinema server on the NAS.';
    }
    try {
      final j = jsonDecode(e.body);
      if (j is Map) {
        final err = '${j['error'] ?? ''}';
        final msg = '${j['message'] ?? ''}'.trim();
        if (err == 'machine_translate_not_configured' ||
            err == 'deepl_not_configured') {
          return msg.isNotEmpty
              ? msg
              : 'Machine translation is not configured on the server (set GOOGLE_TRANSLATE_API_KEY).';
        }
        if (err == 'translate_api_unavailable' ||
            err == 'use_async_for_batch') {
          return 'Update Home Cinema server on the NAS (translation API not available).';
        }
    if (err == 'path_not_in_catalog') {
      return msg.isNotEmpty
          ? msg
          : 'Episode not found in server catalog — syncing library, then retry.';
    }
    if (err == 'translation_save_timed_out') {
      return msg.isNotEmpty
          ? msg
          : 'Saving translated metadata timed out — check the server catalog is not busy, then retry.';
    }
    if (msg.isNotEmpty) return msg;
        if (err.isNotEmpty) return err;
      }
    } catch (_) {
      /* fall through */
    }
    return e.body.length > 200 ? '${e.body.substring(0, 200)}…' : e.body;
  }
  return e.toString();
}

Map<String, dynamic>? _cachedTranslateCaps;
DateTime? _cachedTranslateCapsAt;

Future<Map<String, dynamic>> fetchTranslateCapabilities(
  HomeCinemaClient client, {
  bool forceRefresh = false,
}) async {
  final now = DateTime.now();
  if (!forceRefresh &&
      _cachedTranslateCaps != null &&
      _cachedTranslateCapsAt != null &&
      now.difference(_cachedTranslateCapsAt!) < const Duration(minutes: 5)) {
    return _cachedTranslateCaps!;
  }
  try {
    final caps = await client.libraryMetadataTranslateCapabilities();
    _cachedTranslateCaps = caps;
    _cachedTranslateCapsAt = now;
    return caps;
  } on HomeCinemaHttpException catch (e) {
    return {
      'ok': false,
      'capsUnavailable': true,
      'error': 'translate_api_unavailable',
      'httpStatus': e.statusCode,
      'scopes': <String>[],
    };
  } catch (_) {
    return {
      'ok': false,
      'capsUnavailable': true,
      'error': 'translate_api_unavailable',
      'scopes': <String>[],
    };
  }
}

Future<void> _syncCatalogIncrementalForDrift(HomeCinemaClient client) async {
  try {
    await client.libraryCatalogIncremental(
      requestTimeout: const Duration(seconds: 60),
    );
  } catch (_) {
    /* catalog drift — best effort */
  }
}

/// Pull catalog row changes from the server without triggering a full library walk.
Future<void> _syncCatalogChangesLightweight(
  HomeCinemaClient client, {
  int? sinceRevision,
}) async {
  try {
    int since = sinceRevision ?? 0;
    if (since <= 0) {
      final meta = await client.libraryCatalogMeta();
      if (meta['ok'] != true) return;
      final rev = (meta['catalogRevision'] as num?)?.toInt() ?? 0;
      if (rev <= 0) return;
      since = rev - 1;
    }
    await client.libraryCatalogChangesSince(sinceRevision: since);
  } catch (_) {
    /* UI can still refresh from SSE or next open */
  }
}

bool _isPathNotInCatalogError(Object e) {
  if (e is! HomeCinemaHttpException || e.statusCode != 404) return false;
  try {
    final j = jsonDecode(e.body);
    if (j is Map) {
      final err = '${j['error'] ?? ''}';
      return err == 'path_not_in_catalog' || err == 'not_found';
    }
  } catch (_) {
    /* ignore */
  }
  return false;
}

Future<Map<String, dynamic>> _pollTranslateJob(
  HomeCinemaClient client,
  String jobId, {
  void Function(int done, int total, String? message)? onProgress,
}) async {
  const maxWait = Duration(minutes: 30);
  const pollEvery = Duration(milliseconds: 800);
  const savingPhaseTimeout = Duration(minutes: 3);
  final deadline = DateTime.now().add(maxWait);
  DateTime? savingPhaseStarted;

  while (DateTime.now().isBefore(deadline)) {
    final st = await client.libraryMetadataTranslateStatus(jobId);
    if (st['ok'] != true) {
      throw StateError('${st['error'] ?? 'unknown_job'}');
    }
    final state = '${st['state'] ?? ''}';
    final doneRaw = st['done'];
    final totalRaw = st['total'];
    final done = doneRaw is num ? doneRaw.toInt() : 0;
    final total = totalRaw is num ? totalRaw.toInt() : 0;
    final message = st['message'] is String ? st['message'] as String : null;
    onProgress?.call(done, total, message);

    if (state == 'done') {
      return st;
    }
    if (state == 'error') {
      throw StateError('${st['error'] ?? 'metadata_translate_failed'}');
    }
    final inSavingPhase =
        state == 'running' && total > 0 && done >= total;
    if (inSavingPhase) {
      savingPhaseStarted ??= DateTime.now();
      onProgress?.call(done, total, 'Saving catalog changes…');
      if (DateTime.now().difference(savingPhaseStarted!) >
          savingPhaseTimeout) {
        throw StateError('translation_save_timed_out');
      }
    } else {
      savingPhaseStarted = null;
    }
    await Future<void>.delayed(pollEvery);
  }
  throw StateError('translation_timed_out');
}

Future<Map<String, dynamic>> _translateEpisodeSync(
  HomeCinemaClient client, {
  required int root,
  required String path,
  int? tmdbTvId,
  int? seasonNumber,
  int? episodeNumber,
}) async {
  try {
    return await client.libraryMetadataTranslateToEnglish(
      root: root,
      path: path,
      tmdbTvId: tmdbTvId,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      requestTimeout: const Duration(minutes: 3),
    );
  } on HomeCinemaHttpException catch (e) {
    if (!_isPathNotInCatalogError(e)) rethrow;
    await _syncCatalogIncrementalForDrift(client);
    return client.libraryMetadataTranslateToEnglish(
      root: root,
      path: path,
      tmdbTvId: tmdbTvId,
      seasonNumber: seasonNumber,
      episodeNumber: episodeNumber,
      requestTimeout: const Duration(minutes: 3),
    );
  }
}

/// User-triggered metadata translation — server writes catalog; client syncs after.
Future<bool> translateMetadataToEnglish(
  BuildContext context, {
  required HomeCinemaClient client,
  required int root,
  MetadataTranslateScope scope = MetadataTranslateScope.episode,
  String? path,
  int? tmdbTvId,
  String? showTitle,
  int? seasonNumber,
  int? episodeNumber,
  void Function(
    Map<String, dynamic> fields, {
    String? source,
    int? catalogRevision,
  })? onFieldsUpdated,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? progressSnack;

  final caps = await fetchTranslateCapabilities(client);
  if (!translateCapabilitiesAvailable(caps)) {
    messenger?.showSnackBar(
      SnackBar(content: Text(translateCapabilitiesUnavailableMessage(caps))),
    );
    return false;
  }
  final available = defaultTranslateScopesFromCapabilities(caps);
  if (!available.contains(scope)) {
    messenger?.showSnackBar(
      SnackBar(content: Text(translateCapabilitiesUnavailableMessage(caps))),
    );
    return false;
  }

  void showProgress(String text) {
    progressSnack?.close();
    progressSnack = messenger?.showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
        duration: const Duration(minutes: 30),
      ),
    );
  }

  void hideProgressSnack() {
    progressSnack?.close();
    progressSnack = null;
  }

  showProgress('Translating metadata to English…');

  var pausedBackground = false;
  try {
    await client.libraryCatalogBackgroundPauseSet(paused: true);
    pausedBackground = true;

    Map<String, dynamic> raw;
    if (scope == MetadataTranslateScope.episode) {
      if (path == null || path.trim().isEmpty) {
        hideProgressSnack();
        messenger?.showSnackBar(
          const SnackBar(content: Text('Missing episode path.')),
        );
        return false;
      }
      raw = await _translateEpisodeSync(
        client,
        root: root,
        path: path,
        tmdbTvId: tmdbTvId,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
      );
    } else {
      final scopeStr =
          scope == MetadataTranslateScope.season ? 'season' : 'show';
      if (scope == MetadataTranslateScope.season && seasonNumber == null) {
        hideProgressSnack();
        messenger?.showSnackBar(
          const SnackBar(content: Text('Missing season number.')),
        );
        return false;
      }
      final started = await client.libraryMetadataTranslateToEnglishAsync(
        root: root,
        scope: scopeStr,
        tmdbTvId: tmdbTvId,
        showTitle: showTitle,
        seasonNumber: seasonNumber,
      );
      if (started['ok'] != true) {
        final msg =
            '${started['message'] ?? started['error'] ?? 'Translation failed'}';
        hideProgressSnack();
        messenger?.showSnackBar(SnackBar(content: Text(msg)));
        return false;
      }
      final jobId = '${started['jobId'] ?? ''}'.trim();
      if (jobId.isEmpty) {
        throw StateError('missing_job_id');
      }
      raw = await _pollTranslateJob(
        client,
        jobId,
        onProgress: (done, total, message) {
          final label = message?.trim().isNotEmpty == true
              ? message!.trim()
              : 'Translating… $done${total > 0 ? ' / $total' : ''}';
          showProgress(label);
        },
      );
    }

    hideProgressSnack();

    final jobDone = raw['state'] == 'done';
    if (raw['ok'] != true && !jobDone) {
      final msg = '${raw['message'] ?? raw['error'] ?? 'Translation failed'}';
      hideProgressSnack();
      messenger?.showSnackBar(SnackBar(content: Text(msg)));
      return false;
    }

    final translated =
        raw['translated'] == true || (jobDone && raw['ok'] == true);
    final source = raw['source'] is String ? raw['source'] as String : null;
    final fieldsRaw = raw['fields'];
    final fields = fieldsRaw is Map
        ? Map<String, dynamic>.from(fieldsRaw as Map)
        : <String, dynamic>{};
    final revRaw = raw['catalogRevision'];
    final catalogRevision = revRaw is int
        ? revRaw
        : revRaw is num
            ? revRaw.toInt()
            : null;

    onFieldsUpdated?.call(
      fields,
      source: source,
      catalogRevision: catalogRevision,
    );

    messenger?.showSnackBar(
      SnackBar(content: Text(translateSourceLabel(source))),
    );

    if (translated || catalogRevision != null) {
      unawaited(
        _syncCatalogChangesLightweight(
          client,
          sinceRevision: catalogRevision != null && catalogRevision > 0
              ? catalogRevision - 1
              : null,
        ),
      );
    }
    return translated;
  } catch (e) {
    hideProgressSnack();
    messenger?.showSnackBar(
      SnackBar(content: Text(translateErrorMessage(e))),
    );
    return false;
  } finally {
    hideProgressSnack();
    if (pausedBackground) {
      try {
        await client.libraryCatalogBackgroundPauseSet(paused: false);
      } catch (_) {
        /* server may be offline */
      }
    }
  }
}

bool catalogItemSupportsEnglishTranslation(Map<String, dynamic> item) {
  final k = '${item['kind'] ?? ''}'.toLowerCase();
  final c = '${item['category'] ?? ''}'.toLowerCase();
  if (k == 'music' || c == 'music') return false;
  if (k == 'music_video' || c == 'music_video') return false;
  if (item['pinnedMusicVideo'] == true) return false;
  if (!metaLooksLikeMovie(item) && !metaLooksLikeTv(item)) return false;
  return catalogItemNeedsEnglishTranslation(item);
}

/// Show hub / batch translate: series summary plus any episode metadata text.
bool catalogTvShowSupportsEnglishTranslation(
  Map<String, dynamic> showSeed,
  Iterable<Map<String, dynamic>> episodes,
) {
  final base = <String, dynamic>{
    'kind': 'tv',
    'category': 'tv',
    ...showSeed,
  };
  if (catalogItemNeedsEnglishTranslation(base)) return true;
  for (final ep in episodes) {
    if (catalogItemNeedsEnglishTranslation({...base, ...ep})) return true;
  }
  return false;
}

int? catalogEpisodeNumber(Map<String, dynamic> item) {
  final ep = item['episodeNumber'] ?? item['episode'];
  if (ep is num) return ep.toInt();
  return int.tryParse('$ep');
}

int? catalogSeasonNumber(Map<String, dynamic> item) {
  final sn = item['seasonNumber'] ?? item['season'];
  if (sn is num) return sn.toInt();
  return int.tryParse('$sn');
}

int? catalogTmdbTvId(Map<String, dynamic> item) {
  final id = item['tmdbId'];
  if (id is num && id.toInt() > 0) return id.toInt();
  return null;
}

Set<MetadataTranslateScope> tvTranslateScopesForItem(
  Map<String, dynamic> item,
  Set<MetadataTranslateScope> serverScopes,
) {
  final out = <MetadataTranslateScope>{};
  if (serverScopes.contains(MetadataTranslateScope.episode)) {
    out.add(MetadataTranslateScope.episode);
  }
  if (serverScopes.contains(MetadataTranslateScope.season) &&
      catalogSeasonNumber(item) != null) {
    out.add(MetadataTranslateScope.season);
  }
  if (serverScopes.contains(MetadataTranslateScope.show) &&
      (catalogTmdbTvId(item) != null ||
          '${item['tvShowTitle'] ?? item['title'] ?? ''}'.trim().isNotEmpty)) {
    out.add(MetadataTranslateScope.show);
  }
  return out;
}

/// Scopes for a TV show hub (season scope when any episode has a season number).
Set<MetadataTranslateScope> tvShowHubTranslateScopes(
  Map<String, dynamic> showSeed,
  Set<MetadataTranslateScope> serverScopes,
  Iterable<Map<String, dynamic>> episodes,
) {
  final out = <MetadataTranslateScope>{};
  if (serverScopes.contains(MetadataTranslateScope.episode)) {
    out.add(MetadataTranslateScope.episode);
  }
  if (serverScopes.contains(MetadataTranslateScope.season) &&
      episodes.any((e) => catalogSeasonNumber(e) != null)) {
    out.add(MetadataTranslateScope.season);
  }
  if (serverScopes.contains(MetadataTranslateScope.show) &&
      (catalogTmdbTvId(showSeed) != null ||
          '${showSeed['tvShowTitle'] ?? showSeed['title'] ?? ''}'
              .trim()
              .isNotEmpty)) {
    out.add(MetadataTranslateScope.show);
  }
  return out;
}

/// TV menus list whole-show batch before per-episode actions.
const tvTranslateScopeDisplayOrder = [
  MetadataTranslateScope.show,
  MetadataTranslateScope.season,
  MetadataTranslateScope.episode,
];
