class ImmichHttpException implements Exception {
  const ImmichHttpException(this.statusCode, this.body);
  final int statusCode;
  final String body;

  bool get isUnauthorized => statusCode == 401 || statusCode == 403;

  @override
  String toString() =>
      'Immich HTTP $statusCode: ${body.length > 200 ? '${body.substring(0, 200)}…' : body}';
}
