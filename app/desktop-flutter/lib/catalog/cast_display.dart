/// Shared cast / metadata display helpers for catalog and player screens.

List<Map<String, String>> parseTopCast(dynamic v) {
  if (v is! List<dynamic>) return [];
  final out = <Map<String, String>>[];
  for (final x in v) {
    if (x is Map) {
      final name = '${x['name'] ?? ''}'.trim();
      final role =
          '${x['role'] ?? x['character'] ?? ''}'.trim();
      final profile = '${x['profileUrl'] ?? ''}'.trim();
      final profileLocalKey = '${x['profileLocalKey'] ?? ''}'.trim();
      if (name.isNotEmpty) {
        out.add({
          'name': name,
          'role': role,
          'profileUrl': profile,
          'profileLocalKey': profileLocalKey,
        });
      }
    }
  }
  return out;
}

List<String> genreNamesList(Map<String, dynamic> d) {
  final gn = d['genreNames'];
  if (gn is List) {
    return gn
        .map((e) => '$e'.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }
  final g = '${d['genres'] ?? d['genre'] ?? ''}'.trim();
  if (g.isEmpty) return [];
  return g
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

/// TMDB string-list fields (`directors`, `writers`, `studios`, `keywords`).
List<String> stringMetaList(Map<String, dynamic> d, String key) {
  final v = d[key];
  if (v is! List) return const [];
  return v
      .map((e) => '$e'.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

String? imdbIdFromMeta(Map<String, dynamic> d) {
  final raw = '${d['imdbId'] ?? d['imdb_id'] ?? ''}'.trim();
  if (raw.isEmpty) return null;
  return RegExp(r'^tt\d+$', caseSensitive: false).hasMatch(raw) ? raw : null;
}

/// Wall-clock end time label when [runtime] / [durationSec] is known.
String? endsAtLabel({
  required Map<String, dynamic> m,
  double? fileDurationSec,
  DateTime? now,
}) {
  Duration? dur;
  if (fileDurationSec != null && fileDurationSec >= 1) {
    dur = Duration(seconds: fileDurationSec.round());
  } else {
    final ds = m['durationSec'];
    if (ds is num && ds >= 1) {
      dur = Duration(seconds: ds.round());
    } else {
      final rt = m['runtime'];
      if (rt is num && rt > 0) {
        dur = Duration(minutes: rt.round());
      }
    }
  }
  if (dur == null || dur.inSeconds < 60) return null;
  final end = (now ?? DateTime.now()).add(dur);
  final h = end.hour;
  final mnt = end.minute.toString().padLeft(2, '0');
  final h12 = h % 12 == 0 ? 12 : h % 12;
  final ampm = h >= 12 ? 'PM' : 'AM';
  return 'Ends at $h12:$mnt $ampm';
}

String? formatVoteCount(dynamic v) {
  if (v is! num || v <= 0) return null;
  final n = v.round();
  if (n >= 1_000_000) {
    return '${(n / 1_000_000).toStringAsFixed(1)}M votes';
  }
  if (n >= 1_000) {
    return '${(n / 1_000).toStringAsFixed(1)}K votes';
  }
  return '$n votes';
}

String? episodeAirDateLabel(Map<String, dynamic> m) {
  final s =
      '${m['episodeAirDate'] ?? m['episode_air_date'] ?? m['aired'] ?? m['airDate'] ?? ''}'
          .trim();
  if (s.isEmpty) return null;
  final iso = RegExp(r'^\d{4}-\d{2}-\d{2}').firstMatch(s);
  if (iso != null) return iso.group(0);
  return s.length >= 10 ? s.substring(0, 10) : s;
}

String? movieReleaseDateLabel(Map<String, dynamic> m) {
  final s = '${m['releaseDate'] ?? m['release_date'] ?? ''}'.trim();
  if (s.isEmpty) return null;
  final iso = RegExp(r'^\d{4}-\d{2}-\d{2}').firstMatch(s);
  if (iso != null) return iso.group(0);
  return s.length >= 10 ? s.substring(0, 10) : s;
}

String? formatRuntimeLabel(Map<String, dynamic> m) {
  final dur = m['durationSec'];
  if (dur is num && dur >= 60) {
    final mins = (dur / 60).round();
    if (mins >= 60) {
      final h = mins ~/ 60;
      final r = mins % 60;
      return r > 0 ? '${h}h ${r}m' : '${h}h';
    }
    return '${mins}m';
  }
  final rt = m['runtime'];
  if (rt is num && rt > 0) {
    final mins = rt.round();
    if (mins >= 60) {
      final h = mins ~/ 60;
      final r = mins % 60;
      return r > 0 ? '${h}h ${r}m' : '${h}h';
    }
    return '${mins}m';
  }
  return null;
}

bool metaLooksLikeTv(Map<String, dynamic>? m) {
  if (m == null) return false;
  final k = '${m['kind'] ?? ''}'.toLowerCase();
  final c = '${m['category'] ?? ''}'.toLowerCase();
  if (k == 'tv' || c == 'tv') return true;
  if ('${m['source'] ?? ''}'.toLowerCase() == 'tvdb') return true;
  final showTitle = '${m['tvShowTitle'] ?? ''}'.trim();
  final hasSeason = m['seasonNumber'] != null || m['season'] != null;
  final hasEpisode = m['episodeNumber'] != null || m['episode'] != null;
  if (showTitle.isNotEmpty && (hasSeason || hasEpisode)) return true;
  if (m['episodeTitle'] is String &&
      (m['episodeTitle'] as String).trim().isNotEmpty &&
      showTitle.isNotEmpty) {
    return true;
  }
  return false;
}

bool metaLooksLikeMovie(Map<String, dynamic>? m) {
  if (m == null) return false;
  final k = '${m['kind'] ?? ''}'.toLowerCase();
  final c = '${m['category'] ?? ''}'.toLowerCase();
  return k == 'movie' || c == 'movie';
}

(int?, int?) seasonEpisodeFromTvPath(String rel) {
  final norm = rel.replaceAll(r'\', '/');
  final match = RegExp(r'[Ss](\d{1,2})[Ee](\d{1,4})\b').firstMatch(norm);
  if (match == null) return (null, null);
  return (int.tryParse(match.group(1)!), int.tryParse(match.group(2)!));
}

(int?, int?) tvSeasonEpisodeNumbers(
  Map<String, dynamic>? m, {
  String? relativePath,
}) {
  if (m == null) return (null, null);
  int? readSeason() {
    final v = m['seasonNumber'] ?? m['season'];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v'.trim());
  }

  int? readEpisode() {
    final v = m['episodeNumber'] ?? m['episode'];
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('$v'.trim());
  }

  var s = readSeason();
  var e = readEpisode();
  if (relativePath != null) {
    final path = seasonEpisodeFromTvPath(relativePath);
    s ??= path.$1;
    e ??= path.$2;
  }
  return (s, e);
}
