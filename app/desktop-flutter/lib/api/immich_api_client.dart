import 'dart:convert';
import 'dart:io';

import 'package:http/io_client.dart';
import 'package:http/http.dart' as http;

import '../config/immich_config.dart';
import '../photos/photos_models.dart';
import 'immich_http_exception.dart';

/// Direct Immich REST client (`x-api-key` auth). Separate from [HomeCinemaClient].
class ImmichApiClient {
  ImmichApiClient({
    String? base,
    String? apiKey,
    String? baseUrlOverride,
    this.timeout = const Duration(seconds: 60),
  })  : _baseOverride = baseUrlOverride,
        _apiKeyOverride = apiKey,
        _explicitBase = base,
        _http = _createIoClient(24);

  final String? _explicitBase;
  final String? _apiKeyOverride;
  final String? _baseOverride;
  final Duration timeout;
  final IOClient _http;

  String? _resolvedBase;
  String? _resolvedKey;

  static IOClient _createIoClient(int maxConnectionsPerHost) {
    final hc = HttpClient();
    hc.maxConnectionsPerHost = maxConnectionsPerHost;
    hc.idleTimeout = const Duration(hours: 24);
    return IOClient(hc);
  }

  void configure({
    required String base,
    required String apiKey,
  }) {
    _resolvedBase = base.replaceAll(RegExp(r'/+$'), '');
    _resolvedKey = apiKey.trim();
  }

  String get base {
    if (_resolvedBase != null && _resolvedBase!.isNotEmpty) {
      return _resolvedBase!;
    }
    if (_explicitBase != null && _explicitBase!.isNotEmpty) {
      return _explicitBase!.replaceAll(RegExp(r'/+$'), '');
    }
    return resolveImmichBaseUrl(settingsOverride: _baseOverride);
  }

  String get apiKey {
    if (_resolvedKey != null && _resolvedKey!.isNotEmpty) return _resolvedKey!;
    if (_apiKeyOverride != null && _apiKeyOverride!.isNotEmpty) {
      return _apiKeyOverride!;
    }
    return immichApiKeyFromEnv();
  }

  bool get isConfigured => apiKey.trim().isNotEmpty;

  Map<String, String> get _headers => {
        'x-api-key': apiKey,
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  Uri _uri(String path, [Map<String, String>? query]) {
    final p = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$base$p').replace(queryParameters: query);
  }

  void close() => _http.close();

  Future<Map<String, dynamic>> ping() async =>
      _getJson('/server/ping');

  Future<Map<String, dynamic>> serverConfig() async =>
      _getJson('/server/config');

  Future<Map<String, dynamic>> getMe() async => _getJson('/users/me');

  /// Users who shared their library with the API key owner.
  Future<List<Map<String, dynamic>>> listPartnersSharedWith() async {
    final j = await _getJsonList(
      '/partners?direction=${Uri.encodeQueryComponent('shared-with')}',
    );
    return j
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<ImmichSearchResult> searchMetadata({
    required int page,
    int size = 100,
    List<String>? userIds,
  }) async {
    final body = <String, dynamic>{'page': page, 'size': size};
    if (userIds != null && userIds.isNotEmpty) {
      body['userIds'] = userIds;
    }
    final j = await _postJson('/search/metadata', body);
    return ImmichSearchResult.fromSearchResponse(j);
  }

  Future<List<ImmichAlbum>> listAlbums({bool shared = false}) async {
    final path = shared ? '/albums?shared=true' : '/albums';
    final j = await _getJsonList(path);
    return j
        .whereType<Map>()
        .map((e) => ImmichAlbum.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<ImmichAlbum> getAlbum(String albumId) async {
    final j = await _getJson('/albums/${Uri.encodeComponent(albumId)}');
    return ImmichAlbum.fromJson(j);
  }

  Future<ImmichAsset> getAsset(String assetId) async {
    final j = await _getJson('/assets/${Uri.encodeComponent(assetId)}');
    return ImmichAsset.fromJson(j);
  }

  Future<List<int>?> readAuthenticatedBytes(
    Uri uri, {
    Duration? timeout,
  }) async {
    if (!isConfigured) return null;
    try {
      final r = await _http
          .get(uri, headers: {'x-api-key': apiKey, 'Accept': '*/*'})
          .timeout(timeout ?? this.timeout);
      if (r.statusCode == 404) return null;
      if (r.statusCode >= 200 && r.statusCode < 300) {
        return r.bodyBytes;
      }
      if (r.statusCode >= 500) {
        throw ImmichHttpException(
          r.statusCode,
          'GET $uri failed: ${r.body}',
        );
      }
      return null;
    } on ImmichHttpException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _getJson(String path) async {
    final r = await _http
        .get(_uri(path), headers: _headers)
        .timeout(timeout);
    return _decodeObject(r);
  }

  Future<List<dynamic>> _getJsonList(String path) async {
    final r = await _http
        .get(_uri(path), headers: _headers)
        .timeout(timeout);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw ImmichHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is List) return j;
    throw const FormatException('Expected JSON array');
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final r = await _http
        .post(
          _uri(path),
          headers: _headers,
          body: jsonEncode(body),
        )
        .timeout(timeout);
    return _decodeObject(r);
  }

  Map<String, dynamic> _decodeObject(http.Response r) {
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw ImmichHttpException(r.statusCode, r.body);
    }
    final j = jsonDecode(r.body);
    if (j is Map<String, dynamic>) return j;
    if (j is Map) return Map<String, dynamic>.from(j);
    throw const FormatException('Expected JSON object');
  }
}
