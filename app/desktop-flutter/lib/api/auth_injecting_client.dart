import 'package:http/http.dart' as http;

/// Injects `Authorization: Bearer` and surfaces 401/403 to [onUnauthorized].
class AuthInjectingClient extends http.BaseClient {
  AuthInjectingClient(
    this._inner, {
    required this.tokenProvider,
    this.onUnauthorized,
    this.skipAuthPathPrefix,
  });

  final http.Client _inner;
  final String? Function() tokenProvider;
  final void Function()? onUnauthorized;
  /// When the request URL path starts with this, do not treat 401 as logout
  /// (e.g. `/api/auth/` login failures).
  final String? skipAuthPathPrefix;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final token = tokenProvider()?.trim();
    if (token != null &&
        token.isNotEmpty &&
        !request.headers.containsKey('authorization') &&
        !request.headers.containsKey('Authorization')) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    final res = await _inner.send(request);
    if (res.statusCode == 401 || res.statusCode == 403) {
      final path = request.url.path;
      final skip = skipAuthPathPrefix;
      if (skip == null || !path.startsWith(skip)) {
        onUnauthorized?.call();
      }
    }
    return res;
  }

  @override
  void close() => _inner.close();
}
