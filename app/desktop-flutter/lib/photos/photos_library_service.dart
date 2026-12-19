import '../api/immich_api_client.dart';
import '../api/immich_http_exception.dart';
import '../config/immich_config.dart';
import '../storage/immich_settings_store.dart';
import 'photos_models.dart';

class PhotosConnectionTestResult {
  const PhotosConnectionTestResult({
    required this.ok,
    this.ping,
    this.config,
    this.error,
  });

  final bool ok;
  final Map<String, dynamic>? ping;
  final Map<String, dynamic>? config;
  final String? error;
}

class PhotosLibraryService {
  PhotosLibraryService(
    this.client, {
    ImmichSettingsStore? settings,
  }) : _settings = settings ?? ImmichSettingsStore();

  final ImmichApiClient client;
  final ImmichSettingsStore _settings;

  List<ImmichAsset> _timeline = [];
  List<ImmichAlbum> _albums = [];
  List<String> _sharedPartnerUserIds = [];
  int? _timelineNextPage;
  bool _loading = false;
  Object? _lastError;
  String? _statusNote;

  List<ImmichAsset> get timeline => List.unmodifiable(_timeline);
  List<ImmichAlbum> get albums => List.unmodifiable(_albums);
  List<String> get sharedPartnerUserIds =>
      List.unmodifiable(_sharedPartnerUserIds);
  int? get timelineNextPage => _timelineNextPage;
  bool get loading => _loading;
  Object? get lastError => _lastError;
  String? get statusNote => _statusNote;
  ImmichSettingsStore get settings => _settings;

  Future<void> refreshConfiguration() async {
    await _settings.ensureLoaded();
    final key = _effectiveApiKey();
    final base = resolveImmichBaseUrl(
      settingsOverride: _settings.cachedBaseUrlOverride,
    );
    if (key.isNotEmpty) {
      client.configure(base: base, apiKey: key);
    }
  }

  bool get isConfigured {
    final envKey = immichApiKeyFromEnv();
    if (envKey.isNotEmpty) return true;
    return (_settings.cachedApiKey ?? '').trim().isNotEmpty;
  }

  String _effectiveApiKey() {
    final env = immichApiKeyFromEnv();
    if (env.isNotEmpty) return env;
    return _settings.cachedApiKey?.trim() ?? '';
  }

  Future<PhotosConnectionTestResult> testConnection() async {
    await refreshConfiguration();
    if (!client.isConfigured) {
      return const PhotosConnectionTestResult(
        ok: false,
        error: 'Immich API key is not set.',
      );
    }
    try {
      final ping = await client.ping();
      final config = await client.serverConfig();
      return PhotosConnectionTestResult(
        ok: true,
        ping: ping,
        config: config,
      );
    } on ImmichHttpException catch (e) {
      if (e.isUnauthorized) {
        return const PhotosConnectionTestResult(
          ok: false,
          error: 'Immich rejected the API key (401/403). Check your key.',
        );
      }
      return PhotosConnectionTestResult(ok: false, error: e.toString());
    } catch (e) {
      return PhotosConnectionTestResult(ok: false, error: e.toString());
    }
  }

  Future<List<ImmichAsset>> loadTimeline({bool reset = false}) async {
    await refreshConfiguration();
    if (!client.isConfigured) {
      _lastError = StateError('Immich API key is not set');
      return _timeline;
    }
    if (reset) {
      _timeline = [];
      _timelineNextPage = 1;
    }
    if (reset || _sharedPartnerUserIds.isEmpty) {
      _sharedPartnerUserIds = await _loadSharedPartnerUserIds();
    }
    if (_sharedPartnerUserIds.isEmpty) {
      _timeline = [];
      _timelineNextPage = null;
      _lastError = null;
      _statusNote =
          'No partner libraries shared with you yet. Ask them to enable Partner Sharing in Immich.';
      return _timeline;
    }
    final page = _timelineNextPage ?? 1;
    _loading = true;
    _lastError = null;
    _statusNote = null;
    try {
      final result = await client.searchMetadata(
        page: page,
        userIds: _sharedPartnerUserIds,
      );
      if (reset || page == 1) {
        _timeline = result.items;
      } else {
        _timeline = [..._timeline, ...result.items];
      }
      _timelineNextPage = result.nextPage;
      return _timeline;
    } on ImmichHttpException catch (e) {
      _lastError = e;
      if (e.isUnauthorized) {
        _statusNote = 'Immich API key invalid. Open Photos settings.';
      } else if (e.statusCode >= 500) {
        _statusNote =
            'Immich server error (${e.statusCode}). Check proxy and Immich logs.';
      }
      rethrow;
    } finally {
      _loading = false;
    }
  }

  Future<List<ImmichAsset>> loadMoreTimeline() async {
    if (_timelineNextPage == null || _loading) return _timeline;
    return loadTimeline();
  }

  Future<List<ImmichAlbum>> loadAlbums() async {
    await refreshConfiguration();
    if (!client.isConfigured) {
      _lastError = StateError('Immich API key is not set');
      return _albums;
    }
    _loading = true;
    _lastError = null;
    try {
      _albums = await client.listAlbums(shared: true);
      return _albums;
    } on ImmichHttpException catch (e) {
      _lastError = e;
      if (e.isUnauthorized) {
        _statusNote = 'Immich API key invalid. Open Photos settings.';
      } else if (e.statusCode >= 500) {
        _statusNote =
            'Immich server error (${e.statusCode}). Check proxy and Immich logs.';
      }
      rethrow;
    } finally {
      _loading = false;
    }
  }

  Future<ImmichAlbum> loadAlbumDetail(String albumId) async {
    await refreshConfiguration();
    return client.getAlbum(albumId);
  }

  Future<ImmichAsset> loadAsset(String assetId) async {
    await refreshConfiguration();
    return client.getAsset(assetId);
  }

  Future<List<String>> _loadSharedPartnerUserIds() async {
    final partners = await client.listPartnersSharedWith();
    return partners
        .map((p) => '${p['id'] ?? ''}'.trim())
        .where((id) => id.isNotEmpty)
        .toList();
  }
}
