import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'homecinema_client.dart';

/// Subscribes to `GET /api/cast/session/events` (SSE). Reconnects with backoff on errors.
class CastSseClient {
  CastSseClient({
    required Uri Function() eventsUri,
    required this.onCastSession,
    this.onConnected,
    this.onError,
    this.tokenProvider,
  }) : eventsUri = eventsUri;

  final Uri Function() eventsUri;
  final void Function(Map<String, dynamic>? session) onCastSession;
  final void Function()? onConnected;
  final void Function(Object e)? onError;
  final String? Function()? tokenProvider;

  http.Client? _http;
  StreamSubscription<List<int>>? _sub;
  final List<int> _lineBytes = [];
  bool _stopRequested = false;
  Timer? _retry;
  static const _initialRetry = Duration(seconds: 8);
  static const _maxRetry = Duration(seconds: 60);
  Duration _backoff = _initialRetry;

  void connect() {
    _stopRequested = false;
    _retry?.cancel();
    _retry = null;
    _backoff = _initialRetry;
    unawaited(_startConnection());
  }

  void disconnect() {
    _stopRequested = true;
    _retry?.cancel();
    _retry = null;
    unawaited(_sub?.cancel());
    _sub = null;
    _http?.close();
    _http = null;
    _lineBytes.clear();
    _backoff = _initialRetry;
  }

  Future<void> _startConnection() async {
    if (_stopRequested) return;
    await _sub?.cancel();
    _sub = null;
    _http?.close();
    _http = http.Client();
    _lineBytes.clear();

    try {
      final req = http.Request('GET', eventsUri());
      req.headers['Accept'] = 'text/event-stream';
      req.headers['Cache-Control'] = 'no-cache';
      final t = tokenProvider?.call()?.trim();
      if (t != null && t.isNotEmpty) {
        req.headers['Authorization'] = 'Bearer $t';
      }
      final streamed = await _http!.send(req);
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        final body = await streamed.stream.bytesToString();
        onError?.call(HomeCinemaHttpException(streamed.statusCode, body));
        _http?.close();
        _http = null;
        _scheduleRetry();
        return;
      }
      _backoff = _initialRetry;
      onConnected?.call();
      _sub = streamed.stream.listen(
        _onBytes,
        onError: _onStreamError,
        onDone: _onStreamDone,
        cancelOnError: true,
      );
    } catch (e) {
      if (!_stopRequested) {
        onError?.call(e);
      }
      _http?.close();
      _http = null;
      _scheduleRetry();
    }
  }

  void _onBytes(List<int> chunk) {
    if (_stopRequested) return;
    for (final b in chunk) {
      if (b == 0x0a) {
        final line = utf8.decode(_lineBytes, allowMalformed: true);
        _lineBytes.clear();
        var trimmed = line;
        if (trimmed.endsWith('\r')) {
          trimmed = trimmed.substring(0, trimmed.length - 1);
        }
        _handleSseLine(trimmed);
      } else {
        _lineBytes.add(b);
      }
    }
  }

  void _handleSseLine(String line) {
    if (_stopRequested) return;
    if (line.startsWith('data: ')) {
      final raw = line.substring(6).trim();
      if (raw.isEmpty) return;
      try {
        final j = jsonDecode(raw);
        if (j is! Map<String, dynamic>) return;
        final session = j['session'];
        if (session == null) {
          onCastSession(null);
        } else if (session is Map) {
          onCastSession(Map<String, dynamic>.from(session));
        }
      } catch (_) {
        /* ignore malformed event */
      }
    }
  }

  void _onStreamError(Object e, StackTrace _) {
    if (_stopRequested) return;
    onError?.call(e);
    _tearDownStream();
    _scheduleRetry();
  }

  void _onStreamDone() {
    if (_stopRequested) return;
    _tearDownStream();
    _scheduleRetry();
  }

  void _tearDownStream() {
    _sub = null;
    _http?.close();
    _http = null;
    _lineBytes.clear();
  }

  void _scheduleRetry() {
    if (_stopRequested) return;
    _retry?.cancel();
    final wait = _backoff;
    _retry = Timer(wait, () {
      if (_stopRequested) return;
      _backoff = Duration(
        milliseconds: (wait.inMilliseconds * 1.5).round().clamp(
          _initialRetry.inMilliseconds,
          _maxRetry.inMilliseconds,
        ),
      );
      unawaited(_startConnection());
    });
  }
}
