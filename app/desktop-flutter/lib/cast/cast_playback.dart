import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/user_interaction_priority.dart';
import '../playback/tv_next_episode.dart';
import '../storage/catalog_local_store.dart';
import 'cast_device_picker.dart';
import 'cast_playback_controller.dart';
import 'cast_playback_state.dart';

/// Saved playback position for cast resume (null when unwatched or nearly complete).
Future<double?> castResumeSecForPlayback(
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
}) async {
  try {
    final row = await client.libraryPlaybackProgressGetOne(
      relativePath,
      root: root,
    );
    if (row == null) return null;
    final p = (row['positionSec'] as num?)?.toDouble();
    final d = (row['durationSec'] as num?)?.toDouble();
    if (p == null || p < 1) return null;
    if (d != null && d > 0 && p / d >= 0.92) return null;
    return p;
  } catch (_) {
    return null;
  }
}

/// Result of a successful Play on TV launch.
class CastPlayResult {
  const CastPlayResult({
    this.deviceName,
    this.launchMode,
    this.sessionId,
    this.fallback = false,
  });

  factory CastPlayResult.fromMap(Map<String, dynamic> map) {
    final device = map['device'];
    String? name;
    if (device is Map) {
      final n = device['name'];
      if (n is String && n.isNotEmpty) name = n;
    }
    final session = map['session'];
    String? sessionId;
    if (session is Map) {
      final sid = session['sessionId'];
      if (sid is String && sid.isNotEmpty) sessionId = sid;
    }
    return CastPlayResult(
      deviceName: name,
      launchMode: map['launchMode'] as String?,
      sessionId: sessionId,
      fallback: map['fallback'] == true,
    );
  }

  final String? deviceName;
  final String? launchMode;
  final String? sessionId;
  final bool fallback;
}

class CastQueueEntry {
  const CastQueueEntry({
    required this.root,
    required this.path,
    this.title,
    this.subtitle,
    this.posterUrl,
  });

  final int root;
  final String path;
  final String? title;
  final String? subtitle;
  final String? posterUrl;

  Map<String, dynamic> toJson() => {
        'root': root,
        'path': path,
        if (title != null && title!.isNotEmpty) 'title': title,
        if (subtitle != null && subtitle!.isNotEmpty) 'subtitle': subtitle,
        if (posterUrl != null && posterUrl!.isNotEmpty) 'posterUrl': posterUrl,
      };
}

/// Build a short binge queue from filename heuristics (next 3 episodes).
List<CastQueueEntry> castBingeQueueFromPath({
  required int root,
  required String relativePath,
  String? title,
  String? subtitle,
}) {
  final out = <CastQueueEntry>[];
  var path = relativePath;
  for (var i = 0; i < 3; i++) {
    final next = guessNextEpisodeRelativePath(path);
    if (next == null || next == path) break;
    out.add(
      CastQueueEntry(
        root: root,
        path: next,
        title: title,
        subtitle: next.split('/').last,
      ),
    );
    path = next;
  }
  return out;
}

Map<String, dynamic> _castSessionBody({
  required int root,
  required String relativePath,
  String? title,
  String? subtitle,
  String? posterUrl,
  double? resumeSec,
  double? durationSec,
  bool? remux,
  List<CastQueueEntry>? queue,
  int? audioIndex,
  int? subtitleIndex,
}) {
  return {
    'root': root,
    'path': relativePath,
    if (title != null && title.isNotEmpty) 'title': title,
    if (subtitle != null && subtitle.isNotEmpty) 'subtitle': subtitle,
    if (posterUrl != null && posterUrl.isNotEmpty) 'posterUrl': posterUrl,
    if (resumeSec != null && resumeSec >= 0) 'resumeSec': resumeSec,
    if (durationSec != null && durationSec > 0) 'durationSec': durationSec,
    if (remux != null) 'remux': remux,
    if (audioIndex != null && audioIndex >= 0) 'audioIndex': audioIndex,
    if (subtitleIndex != null) 'subtitleIndex': subtitleIndex,
    if (queue != null && queue.isNotEmpty)
      'queue': queue.map((e) => e.toJson()).toList(),
  };
}

/// Start a cast session on the server (TV browser receiver picks this up via SSE).
Future<Map<String, dynamic>> startCastPlaybackSession(
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
  String? title,
  String? subtitle,
  String? posterUrl,
  double? resumeSec,
  double? durationSec,
  bool? remux,
  List<CastQueueEntry>? queue,
  int? audioIndex,
  int? subtitleIndex,
}) async {
  return client.castSessionStart(
    _castSessionBody(
      root: root,
      relativePath: relativePath,
      title: title,
      subtitle: subtitle,
      posterUrl: posterUrl,
      resumeSec: resumeSec,
      durationSec: durationSec,
      remux: remux,
      queue: queue,
      audioIndex: audioIndex,
      subtitleIndex: subtitleIndex,
    ),
  );
}

Future<Map<String, dynamic>?> castPlaybackConfig(HomeCinemaClient client) async {
  try {
    return await client.castConfig();
  } catch (_) {
    return null;
  }
}

List<Map<String, dynamic>> _parseCastDevices(Map<String, dynamic> resp) {
  final raw = resp['devices'];
  if (raw is! List) return [];
  return raw
      .whereType<Map>()
      .map((e) => e.map((k, v) => MapEntry('$k', v)))
      .toList();
}

/// Build a binge queue using catalog next-episode resolution (preferred for cast).
Future<List<CastQueueEntry>> buildCastBingeQueueFromCatalog(
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
  String? title,
  Map<String, dynamic>? meta,
  int limit = 3,
}) async {
  if (!relativePathLooksLikeTvEpisode(relativePath)) return const [];

  List<Map<String, dynamic>> items = const [];
  try {
    final raw = await CatalogLocalStore(client.base).readSnapshot();
    if (raw != null) {
      items = parseCatalogPayload(raw).items;
    }
  } catch (_) {}
  if (items.isEmpty) {
    try {
      final tid = (meta?['tmdbId'] as num?)?.toInt();
      final showTitle =
          '${meta?['tvShowTitle'] ?? meta?['showTitle'] ?? title ?? ''}'.trim();
      final scoped = await client.libraryTvShowEpisodes(
        tmdbTvId: tid,
        showTitle: showTitle.isEmpty ? null : showTitle,
        root: root > 0 ? root : null,
      );
      final rawItems = scoped['items'];
      if (rawItems is List) {
        items = rawItems
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {
      return fetchCastBingeQueue(
        client,
        root: root,
        relativePath: relativePath,
        title: title,
        limit: limit,
      );
    }
  }

  final out = <CastQueueEntry>[];
  var path = relativePath;
  var rootId = root;
  Map<String, dynamic>? rowMeta = meta;

  for (var i = 0; i < limit; i++) {
    final candidate = resolveNextTvEpisodeFromCatalog(
      currentPath: path,
      root: rootId,
      meta: rowMeta,
      catalogItems: items,
    );
    if (candidate == null) break;
    final nextPath = candidate.relativePath;
    if (nextPath.isEmpty || nextPath == path) break;
    final row = candidate.catalogRow;
    out.add(
      CastQueueEntry(
        root: candidate.root,
        path: nextPath,
        title: title ??
            (row?['title'] as String?) ??
            (rowMeta?['title'] as String?),
        subtitle: (row?['episodeTitle'] as String?)?.trim() ??
            nextPath.split('/').last,
        posterUrl: row?['posterUrl'] as String?,
      ),
    );
    path = nextPath;
    rootId = candidate.root;
    rowMeta = row != null ? Map<String, dynamic>.from(row) : null;
  }

  if (out.isEmpty) {
    return fetchCastBingeQueue(
      client,
      root: root,
      relativePath: relativePath,
      title: title,
      limit: limit,
    );
  }
  return out;
}

/// Fetch server-side binge queue for TV episodes.
Future<List<CastQueueEntry>> fetchCastBingeQueue(
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
  String? title,
  int limit = 3,
}) async {
  try {
    final resp = await client.castBingeQueue(
      root: root,
      path: relativePath,
      title: title,
      limit: limit,
    );
    final raw = resp['queue'];
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map(
          (q) => CastQueueEntry(
            root: (q['root'] as num?)?.toInt() ?? root,
            path: '${q['path'] ?? ''}',
            title: q['title'] as String?,
            subtitle: q['subtitle'] as String?,
            posterUrl: q['posterUrl'] as String?,
          ),
        )
        .where((e) => e.path.trim().isNotEmpty)
        .toList();
  } catch (_) {
    return castBingeQueueFromPath(
      root: root,
      relativePath: relativePath,
      title: title,
    );
  }
}

/// Launch registered CAF receiver on a chosen device, then start playback.
Future<CastPlayResult> playOnTvCast(
  BuildContext context,
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
  String? title,
  String? subtitle,
  String? posterUrl,
  double? resumeSec,
  double? durationSec,
  bool? remux,
  List<CastQueueEntry>? queue,
  int? audioIndex,
  int? subtitleIndex,
}) {
  return withUserInteractionPriority(
    client,
    () async {
      final raw = await _playOnTvCastInner(
        context,
        client,
        root: root,
        relativePath: relativePath,
        title: title,
        subtitle: subtitle,
        posterUrl: posterUrl,
        resumeSec: resumeSec,
        durationSec: durationSec,
        remux: remux,
        queue: queue,
        audioIndex: audioIndex,
        subtitleIndex: subtitleIndex,
      );
      return CastPlayResult.fromMap(raw);
    },
  );
}

Future<Map<String, dynamic>> _playOnTvCastInner(
  BuildContext context,
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
  String? title,
  String? subtitle,
  String? posterUrl,
  double? resumeSec,
  double? durationSec,
  bool? remux,
  List<CastQueueEntry>? queue,
  int? audioIndex,
  int? subtitleIndex,
}) async {
  final config = await castPlaybackConfig(client);
  if (config == null) {
    throw StateError('Could not reach cast config on the server.');
  }
  if (config['enabled'] != true) {
    throw StateError(
      'Cast playback is not configured. Set CAST_PLAYBACK_BASE_URL on the server.',
    );
  }

  final senderAvailable = config['castSenderAvailable'] == true;
  final receiverAppId = config['receiverAppId'];

  if (!senderAvailable ||
      receiverAppId is! String ||
      receiverAppId.isEmpty) {
    await startCastPlaybackSession(
      client,
      root: root,
      relativePath: relativePath,
      title: title,
      subtitle: subtitle,
      posterUrl: posterUrl,
      resumeSec: resumeSec,
      durationSec: durationSec,
      remux: remux,
      queue: queue,
      audioIndex: audioIndex,
      subtitleIndex: subtitleIndex,
    );
    try {
      final sess = await client.castSessionGet();
      return {'fallback': true, ...sess};
    } catch (_) {
      return {'fallback': true};
    }
  }

  if (!context.mounted) {
    throw StateError('Cancelled');
  }
  final picked = await showCastDevicePicker(
    context,
    loadDevices: () async {
      final devicesResp = await client.castDevices(refresh: true);
      return _parseCastDevices(devicesResp);
    },
  );
  if (picked == null) {
    throw StateError('Cancelled');
  }
  final deviceId = picked['id'];
  if (deviceId is! String || deviceId.isEmpty) {
    throw StateError('Invalid Cast device');
  }

  final body = {
    'deviceId': deviceId,
    ..._castSessionBody(
      root: root,
      relativePath: relativePath,
      title: title,
      subtitle: subtitle,
      posterUrl: posterUrl,
      resumeSec: resumeSec,
      durationSec: durationSec,
      remux: remux,
      queue: queue,
      audioIndex: audioIndex,
      subtitleIndex: subtitleIndex,
    ),
  };

  return await client.castPlay(body);
}

String castPlayOnTvErrorMessage(Object error) {
  if (error is TimeoutException) {
    return 'Cast request timed out. The server may be busy launching on the TV — '
        'check the TV and try again.';
  }
  if (error is HomeCinemaHttpException) {
    if (error.body.contains('"error":"not_found"') ||
        error.body.contains('"error": "not_found"')) {
      return 'Cast API route not found on the server (HTTP ${error.statusCode}). '
          'Redeploy home_cinema_server on the NAS, then retry Play on TV.';
    }
    return error.toString();
  }
  final s = error.toString();
  if (s.contains('TimeoutException') || s.contains('Future not completed')) {
    return 'Cast request timed out. The server may still be connecting to the TV — '
        'wait a few seconds and try again.';
  }
  return s;
}

String castPlayOnTvUserMessage(
  Map<String, dynamic>? config, {
  Map<String, dynamic>? playResult,
}) {
  if (config == null) {
    return 'Could not reach cast config on the server.';
  }
  if (config['enabled'] != true) {
    return 'Set PUBLIC_APP_URL (or CAST_PLAYBACK_BASE_URL) to a LAN address '
        'your TV can reach, then restart the server.';
  }
  if (playResult != null) {
    if (playResult['fallback'] == true) {
      final page = config['receiverPageUrl'];
      if (page is String && page.isNotEmpty) {
        return 'Session started. Open this page on your TV browser: $page';
      }
    }
    final launchMode = playResult['launchMode'];
    final device = playResult['device'];
    if (device is Map) {
      final name = device['name'];
      if (name is String && name.isNotEmpty) {
        if (launchMode == 'default_media') {
          return 'Playing on $name (basic Cast — register TV in Google Cast Console for full receiver)';
        }
        return 'Playing on $name';
      }
    }
    return 'Playing on TV';
  }
  if (config['castSenderAvailable'] == true) {
    return 'Pick a Cast device to start playback.';
  }
  final page = config['receiverPageUrl'];
  if (page is String && page.isNotEmpty) {
    return 'Session started. Open this page on your TV browser: $page';
  }
  return 'Session started. Open /cast-receiver/ on your TV browser.';
}

/// Shared Play on TV handler for player, catalog, and Continue watching.
bool _castPlayInFlight = false;

Future<CastPlayResult?> runPlayOnTv(
  BuildContext context,
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
  String? title,
  String? subtitle,
  String? posterUrl,
  double? resumeSec,
  double? durationSec,
  bool? remux,
  List<CastQueueEntry>? queue,
  Map<String, dynamic>? catalogMeta,
  int? audioIndex,
  int? subtitleIndex,
  VoidCallback? onCastStarted,
  bool navigateToPlayer = false,
}) async {
  if (_castPlayInFlight) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cast is already starting — please wait'),
          duration: Duration(seconds: 3),
        ),
      );
    }
    return null;
  }
  _castPlayInFlight = true;
  final prevCast = castPlaybackController.snapshot.value;
  try {
    return await withUserInteractionPriority(client, () async {
      var effectiveQueue = queue;
      if ((effectiveQueue == null || effectiveQueue.isEmpty) &&
          catalogMeta != null &&
          relativePathLooksLikeTvEpisode(relativePath)) {
        effectiveQueue = await buildCastBingeQueueFromCatalog(
          client,
          root: root,
          relativePath: relativePath,
          title: title ?? relativePath.split('/').last,
          meta: catalogMeta,
        );
      }
      final raw = await _playOnTvCastInner(
        context,
        client,
        root: root,
        relativePath: relativePath,
        title: title,
        subtitle: subtitle,
        posterUrl: posterUrl,
        resumeSec: resumeSec,
        durationSec: durationSec,
        remux: remux,
        queue: effectiveQueue,
        audioIndex: audioIndex,
        subtitleIndex: subtitleIndex,
      );
      final result = CastPlayResult.fromMap(raw);
      onCastStarted?.call();
      if (prevCast != null &&
          prevCast.isActive &&
          (prevCast.relativePath != relativePath || prevCast.root != root)) {
        await castPlaybackController.flushProgressBeforeHandoff();
      }
      final castTitle =
          title?.trim().isNotEmpty == true
              ? title!.trim()
              : relativePath.split('/').last;
      final session = raw['session'];
      final device = raw['device'];
      String? deviceName = result.deviceName;
      if (device is Map) {
        final n = device['name'];
        if (n is String && n.isNotEmpty) deviceName = n;
      }
      if (session is Map) {
        castPlaybackController.attach(
          client,
          CastPlaybackState.fromSessionMap(
            Map<String, dynamic>.from(session),
            root: root,
            relativePath: relativePath,
            title: castTitle,
            subtitle: subtitle,
            posterUrl: posterUrl,
            deviceName: deviceName,
            fallback: result.fallback,
          ),
        );
      } else {
        castPlaybackController.attach(
          client,
          CastPlaybackState.fromPlayResult(
            result,
            root: root,
            relativePath: relativePath,
            title: castTitle,
            subtitle: subtitle,
            posterUrl: posterUrl,
          ),
        );
      }
      if (!context.mounted) return result;
      final cfg = await castPlaybackConfig(client);
      if (!context.mounted) return result;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            castPlayOnTvUserMessage(
              cfg,
              playResult: {
                if (result.fallback) 'fallback': true,
                if (result.deviceName != null)
                  'device': {'name': result.deviceName},
                if (result.launchMode != null) 'launchMode': result.launchMode,
              },
            ),
          ),
        ),
      );
      return result;
    });
  } catch (e) {
    if (e is StateError && e.message == 'Cancelled') return null;
    if (!context.mounted) return null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Play on TV failed: ${castPlayOnTvErrorMessage(e)}')),
    );
    return null;
  } finally {
    _castPlayInFlight = false;
  }
}
