import 'dart:convert';

import 'package:http/http.dart' as http;

import 'http_exception.dart';

/// Minimal Home Cinema API client for the Google TV app.
class TvClient {
  TvClient({required String base, this.timeout = const Duration(seconds: 60)})
      : base = base.replaceAll(RegExp(r'/+$'), '');

  final String base;
  final Duration timeout;

  Uri _uri(String path, [Map<String, String>? query]) {
    final p = path.startsWith('/') ? path : '/$path';
    return Uri.parse(base).replace(path: p, queryParameters: query);
  }

  Future<Map<String, dynamic>> _get(
    String path, [
    Map<String, String>? query,
  ]) async {
    final r = await http.get(_uri(path, query)).timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is! Map<String, dynamic>) {
      throw const FormatException('Expected JSON object');
    }
    return j;
  }

  Future<Map<String, dynamic>> health() => _get('/api/health');

  Future<Map<String, dynamic>> libraryBrowse({
    required String category,
    int offset = 0,
    int limit = 48,
    String letter = 'all',
  }) =>
      _get('/api/library/browse', {
        'category': category,
        'offset': '$offset',
        'limit': '$limit',
        'letter': letter,
      });

  Future<List<Map<String, dynamic>>> libraryPlaybackProgressList() async {
    final r = await _get('/api/library/playback-progress');
    final raw = r['entries'];
    if (raw is! List) return [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> libraryPlaybackProgressPut({
    required int root,
    required String path,
    required double positionSec,
    double? durationSec,
    bool completed = false,
    bool clearCompleted = false,
  }) async {
    final uri = _uri('/api/library/playback-progress', {'root': '$root'});
    final body = jsonEncode({
      'path': path,
      'positionSec': positionSec,
      if (durationSec != null) 'durationSec': durationSec,
      'completed': completed,
      if (clearCompleted) 'clearCompleted': true,
    });
    final r = await http
        .put(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw HomeCinemaHttpException(r.statusCode, r.body);
    }
  }

  Future<Map<String, dynamic>> libraryItemDetailBundle({
    required int root,
    required String path,
  }) =>
      _get('/api/library/item-detail-bundle', {
        'root': '$root',
        'path': path,
      });

  Future<Map<String, dynamic>> tvSeasonInfo({
    required int root,
    required int tmdbId,
    required int season,
  }) =>
      _get('/api/library/tv/season-info', {
        'root': '$root',
        'tmdbId': '$tmdbId',
        'season': '$season',
      });

  Uri libraryFileUri({
    required int root,
    required String path,
    bool remux = false,
    double? startSec,
  }) =>
      _uri('/api/library/file', {
        'root': '$root',
        'path': path,
        if (remux) 'remux': '1',
        if (remux && startSec != null && startSec >= 0.05)
          'startSec': startSec.toStringAsFixed(3),
      });

  String libraryFilePlaybackUrl({
    required int root,
    required String path,
    bool remux = false,
    double? startSec,
  }) =>
      libraryFileUri(
        root: root,
        path: path,
        remux: remux,
        startSec: startSec,
      ).toString();
}
