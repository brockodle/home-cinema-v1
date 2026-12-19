import '../api/homecinema_client.dart';

/// Optional full catalog fetch after other operations.
///
/// Prefer the JSON body returned by `POST …/metadata/apply` or `POST …/file/rename`:
/// `GET /catalog` can still trigger a long full rebuild in edge cases (TTL / clock skew),
/// which may not match the mutation response the client should apply.
Future<Map<String, dynamic>> fetchAuthoritativeSmbCatalog(
  HomeCinemaClient client,
) async {
  return client.libraryCatalog(refresh: false);
}
