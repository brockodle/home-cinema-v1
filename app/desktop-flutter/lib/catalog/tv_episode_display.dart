// Shared TV episode labeling for grids and detail (avoid codec tails as titles).

import 'tv_season_episode_from_path.dart';

int? _episodeNumberFromRow(Map<String, dynamic> ep) {
  final e = ep['episodeNumber'];
  if (e is int) return e;
  if (e is num) return e.toInt();
  return int.tryParse('${ep['episode'] ?? ''}');
}

bool tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(String raw) {
  final t = raw.replaceAll(RegExp(r'[\s._-]+'), '').toLowerCase();
  return RegExp(r'^s\d{1,2}e\d{1,4}$').hasMatch(t) ||
      RegExp(r'^e\d{1,4}$').hasMatch(t) ||
      RegExp(r'^\d{1,2}x\d{1,4}$').hasMatch(t);
}

/// True when [raw] embeds an `SxxEyy` token (filename-style), anywhere in the squashed string.
bool tvEpisodeTextEmbedsSeasonEpisodeFilenameCode(String raw) {
  final squashed = raw.replaceAll(RegExp(r'[\s._-]+'), '').toLowerCase();
  return RegExp(r's\d{1,2}e\d{1,4}').hasMatch(squashed);
}

/// Any string that should never be shown as the episode headline (filename codes, codecs).
bool tvEpisodeHeadlineLooksLikeFilenameJunk(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return true;
  if (tvEpisodeTitleLooksLikeReleaseNoise(t)) return true;
  if (tvEpisodeTitleLooksLikeSeasonEpisodeCodeOnly(t)) return true;
  if (tvEpisodeTextEmbedsSeasonEpisodeFilenameCode(t)) return true;
  return false;
}

bool tvEpisodeTitleLooksLikeReleaseNoise(String raw) {
  final t = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s._-]+'), ' ');
  if (t.isEmpty || t.length > 72) return false;
  return RegExp(
    r'^(?:x264|x265|h264|h265|hevc|avc|vc-?1|mpeg-2|10bit|8bit|'
    r'720p|1080p|2160p|4320p|480p|576p|web-?dl|bluray|bdrip|dvdrip|remux|'
    r'dv|hdr10|hdr|sdr|aac|ac3|eac3|dts|truehd|atmos|repack|proper|internal|'
    r'nf|amzn|hulu|dsnp|atvp)(?:[ .]+(?:x264|x265|720p|1080p|2160p))*$',
  ).hasMatch(t);
}

/// Prefer API `episodeTitle`; never use codec-only or SxxEyy(-plus-noise) stems as the headline.
String tvEpisodePrimaryTitleForMap(Map<String, dynamic> ep) {
  final etRaw = ep['episodeTitle'] ?? ep['episode_title'];
  final et = '${etRaw ?? ''}'.trim();
  if (et.isNotEmpty && !tvEpisodeHeadlineLooksLikeFilenameJunk(et)) {
    return et;
  }
  final show = '${ep['tvShowTitle'] ?? ''}'.trim();
  final rowTitle = '${ep['title'] ?? ''}'.trim();
  if (rowTitle.isNotEmpty &&
      rowTitle != show &&
      !tvEpisodeHeadlineLooksLikeFilenameJunk(rowTitle)) {
    return rowTitle;
  }
  final fn = '${ep['fileName'] ?? ''}'.trim();
  if (fn.isNotEmpty) {
    final stem = fn.replaceFirst(RegExp(r'\.[^.]+$'), '').replaceAll(RegExp(r'[._]+'), ' ').trim();
    if (stem.isNotEmpty &&
        !tvEpisodeHeadlineLooksLikeFilenameJunk(stem) &&
        stem.toLowerCase() != show.toLowerCase()) {
      return stem;
    }
  }
  // Path-aware episode index (slim stubs often lack episodeNumber).
  final en = tvEpisodeNumberFromItem(ep) ?? _episodeNumberFromRow(ep);
  if (en != null) return 'Episode $en';
  return '?';
}

int? _seasonNumberFromRow(Map<String, dynamic> ep) {
  final s = ep['seasonNumber'] ?? ep['season'];
  if (s is int) return s;
  if (s is num) return s.toInt();
  return int.tryParse('$s'.trim());
}

/// Player overlay line under the show logo: `S01E23 · Episode Title`.
String? tvEpisodePlayerOverlayLine(Map<String, dynamic> ep) {
  final sn = _seasonNumberFromRow(ep);
  final en = _episodeNumberFromRow(ep);
  final epTitle = tvEpisodePrimaryTitleForMap(ep).trim();
  final code = (sn != null && en != null)
      ? 'S${sn.toString().padLeft(2, '0')}E${en.toString().padLeft(2, '0')}'
      : null;
  final weakEpisodeFallback =
      en != null && RegExp(r'^Episode\s+' + RegExp.escape('$en') + r'$').hasMatch(epTitle);
  if (code != null &&
      epTitle.isNotEmpty &&
      !weakEpisodeFallback &&
      !tvEpisodeHeadlineLooksLikeFilenameJunk(epTitle) &&
      epTitle.toUpperCase() != code) {
    return '$code · $epTitle';
  }
  if (code != null) return code;
  if (epTitle.isNotEmpty && !tvEpisodeHeadlineLooksLikeFilenameJunk(epTitle)) {
    return epTitle;
  }
  return null;
}
