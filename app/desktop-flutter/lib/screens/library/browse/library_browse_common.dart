import '../../../api/homecinema_client.dart';
import '../../../catalog/tv_season_episode_from_path.dart';

String libraryBrowseErrorMessage(Object? error) {
  if (error is FormatException) return error.message;
  if (error is StateError) return error.message;
  return '$error';
}

bool libraryBrowseResponseLooksValid(Map<String, dynamic> raw) {
  if (raw['ok'] != true) return false;
  return raw['rows'] is List;
}

String libraryBrowseApiMismatchMessage(Map<String, dynamic> raw) {
  if (raw.containsKey('entries') &&
      raw.containsKey('root') &&
      raw['ok'] != true) {
    return 'The NAS is still running the old server: GET /api/library/browse returns '
        'a folder listing (entries), not paged catalog rows (rows). '
        'From HomeCinema run scripts/sync-server-to-docker-server.sh, then on the NAS '
        'run npm run docker:up:build in ~/Docker/home_cinema_server.';
  }
  final err = raw['error'];
  if (err is String && err.trim().isNotEmpty) {
    final msg = raw['message'];
    if (msg is String && msg.trim().isNotEmpty) {
      return '$err: $msg';
    }
    return err.trim();
  }
  if (raw['ok'] == false) {
    return 'Browse API returned ok:false.';
  }
  return 'Browse API returned unexpected JSON (expected ok:true and rows). '
      'Redeploy the latest home_cinema_server to the NAS.';
}

List<Map<String, dynamic>> parseLibraryBrowseRows(Map<String, dynamic> raw) {
  final rows = <Map<String, dynamic>>[];
  final rawRows = raw['rows'];
  if (rawRows is! List) return rows;
  for (final e in rawRows) {
    Map<String, dynamic> row;
    if (e is Map<String, dynamic>) {
      row = e;
    } else if (e is Map) {
      row = Map<String, dynamic>.from(e);
    } else {
      continue;
    }
    if (row.containsKey('_tvHubEpisodes')) {
      row = repairTvBrowseHubRow(row);
    }
    rows.add(row);
  }
  return rows;
}

List<Map<String, dynamic>> filterBrowseRowsBySearch(
  List<Map<String, dynamic>> rows,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return rows;
  return rows.where((r) {
    final title = '${r['title'] ?? r['fileName'] ?? ''}'.toLowerCase();
    final sub = '${r['gridSubtitle'] ?? ''}'.toLowerCase();
    final path = '${r['path'] ?? ''}'.toLowerCase();
    return title.contains(q) || sub.contains(q) || path.contains(q);
  }).toList();
}

/// Fetch all browse rows for a category (paginated API, `limit=0` pages).
Future<List<Map<String, dynamic>>> fetchAllLibraryBrowseRows(
  HomeCinemaClient client, {
  required String category,
  String? letter,
  bool slim = true,
}) async {
  var apiOffset = 0;
  final allRows = <Map<String, dynamic>>[];
  while (true) {
    final raw = await client.libraryBrowse(
      category: category,
      offset: apiOffset,
      letter: letter,
      limit: 0,
      slim: slim,
    );
    if (!libraryBrowseResponseLooksValid(raw)) {
      throw FormatException(libraryBrowseApiMismatchMessage(raw));
    }
    final parsed = parseLibraryBrowseRows(raw);
    allRows.addAll(parsed);
    if (raw['hasMore'] != true || parsed.isEmpty) break;
    apiOffset += parsed.length;
  }
  return allRows;
}
