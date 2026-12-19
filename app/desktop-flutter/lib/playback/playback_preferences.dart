import '../api/homecinema_client.dart';

/// How the player delivers subtitles (embedded / SubDL / sidecar file).
enum SubtitleDelivery {
  off,
  embedded,
  subdl,
  sibling,
}

SubtitleDelivery subtitleDeliveryFromJson(dynamic v) {
  switch ('$v'.trim().toLowerCase()) {
    case 'embedded':
      return SubtitleDelivery.embedded;
    case 'subdl':
      return SubtitleDelivery.subdl;
    case 'sibling':
      return SubtitleDelivery.sibling;
    default:
      return SubtitleDelivery.off;
  }
}

String subtitleDeliveryToJson(SubtitleDelivery d) {
  switch (d) {
    case SubtitleDelivery.off:
      return 'off';
    case SubtitleDelivery.embedded:
      return 'embedded';
    case SubtitleDelivery.subdl:
      return 'subdl';
    case SubtitleDelivery.sibling:
      return 'sibling';
  }
}

/// Per-title playback choices (version file, embedded audio/subtitle tracks).
class PlaybackPreferences {
  const PlaybackPreferences({
    this.relativePath,
    this.audioStreamIndex,
    this.subtitleStreamIndex,
    this.subtitleDelivery = SubtitleDelivery.off,
  });

  /// Selected version file (relative library path).
  final String? relativePath;

  /// ffprobe absolute stream index for audio.
  final int? audioStreamIndex;

  /// ffprobe absolute stream index when [subtitleDelivery] is [SubtitleDelivery.embedded].
  final int? subtitleStreamIndex;

  final SubtitleDelivery subtitleDelivery;

  bool get subtitlesOff => subtitleDelivery == SubtitleDelivery.off;

  bool get subtitlesUseSubdlOverlay =>
      subtitleDelivery == SubtitleDelivery.subdl;

  bool get subtitlesUseEmbedded =>
      subtitleDelivery == SubtitleDelivery.embedded;

  bool get subtitlesUseSibling =>
      subtitleDelivery == SubtitleDelivery.sibling;

  PlaybackPreferences copyWith({
    String? relativePath,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    SubtitleDelivery? subtitleDelivery,
    bool clearRelativePath = false,
    bool clearAudioStreamIndex = false,
    bool clearSubtitleStreamIndex = false,
  }) {
    return PlaybackPreferences(
      relativePath:
          clearRelativePath ? null : (relativePath ?? this.relativePath),
      audioStreamIndex: clearAudioStreamIndex
          ? null
          : (audioStreamIndex ?? this.audioStreamIndex),
      subtitleStreamIndex: clearSubtitleStreamIndex
          ? null
          : (subtitleStreamIndex ?? this.subtitleStreamIndex),
      subtitleDelivery: subtitleDelivery ?? this.subtitleDelivery,
    );
  }

  Map<String, dynamic> toJson() => {
        if (relativePath != null && relativePath!.trim().isNotEmpty)
          'relativePath': relativePath!.trim(),
        if (audioStreamIndex != null) 'audioStreamIndex': audioStreamIndex,
        if (subtitleStreamIndex != null)
          'subtitleStreamIndex': subtitleStreamIndex,
        if (subtitleDelivery != SubtitleDelivery.off)
          'subtitleDelivery': subtitleDeliveryToJson(subtitleDelivery),
      };

  factory PlaybackPreferences.fromJson(Map<String, dynamic> j) {
    int? intField(String k) {
      final v = j[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse('$v');
    }

    final rp = j['relativePath'];
    final subIdx = intField('subtitleStreamIndex');
    final rawDelivery = j['subtitleDelivery'];
    SubtitleDelivery delivery;
    if (rawDelivery != null) {
      delivery = subtitleDeliveryFromJson(rawDelivery);
    } else if (subIdx != null && subIdx >= 0) {
      delivery = SubtitleDelivery.embedded;
    } else {
      delivery = SubtitleDelivery.off;
    }

    return PlaybackPreferences(
      relativePath: rp is String && rp.trim().isNotEmpty ? rp.trim() : null,
      audioStreamIndex: intField('audioStreamIndex'),
      subtitleStreamIndex: subIdx,
      subtitleDelivery: delivery,
    );
  }

  /// Effective relative path for playback (prefs override catalog default).
  String effectiveRelativePath(String catalogPath) {
    final p = relativePath?.trim();
    if (p != null && p.isNotEmpty) return p;
    return catalogPath;
  }
}

/// Build HTTP playback URL applying [prefs] (remux stream indices when [remux]).
String libraryPlaybackUrlWithPreferences(
  HomeCinemaClient client, {
  required int root,
  required String catalogRelativePath,
  required PlaybackPreferences prefs,
  bool remux = false,
  double? startSec,
}) {
  final path = prefs.effectiveRelativePath(catalogRelativePath);
  // Remux never carries softsubs — captions come from the SRT overlay
  // (embedded extract or SubDL), same as direct/SFTP play.
  return client.libraryFilePlaybackUrl(
    path,
    root: root,
    remux: remux,
    startSec: startSec,
    audioIndex: remux ? prefs.audioStreamIndex : null,
    subtitleIndex: remux ? -1 : null,
  );
}

bool catalogItemIsMovieOrTv(Map<String, dynamic> item) {
  if (item['pinnedMusicVideo'] == true) return false;
  final k = '${item['kind'] ?? ''}'.toLowerCase();
  final c = '${item['category'] ?? ''}'.toLowerCase();
  if (k == 'music' || c == 'music') return false;
  if (k == 'music_video' || c == 'music_video') return false;
  return k == 'movie' || c == 'movie' || k == 'tv' || c == 'tv';
}

int playbackPreferencesCoerceRoot(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

/// Stable disk key for TV show–wide SubDL overlay preference (per tmdb tv id).
String? playbackPreferencesTvShowStableKey(Map<String, dynamic> item) {
  final k = '${item['kind'] ?? ''}'.toLowerCase();
  final c = '${item['category'] ?? ''}'.toLowerCase();
  if (k != 'tv' && c != 'tv') return null;
  final tid = item['tmdbId'];
  if (tid is num && tid > 0) return 'tmdb:tv:${tid.toInt()}';
  return null;
}

/// Stable disk key: TMDB movie id when present, else root+path.
String playbackPreferencesStableKey(Map<String, dynamic> item) {
  final k = '${item['kind'] ?? ''}'.toLowerCase();
  final c = '${item['category'] ?? ''}'.toLowerCase();
  final isMovie = k == 'movie' || c == 'movie';
  final tid = item['tmdbId'];
  if (isMovie && tid is num && tid > 0) {
    return 'tmdb:${tid.toInt()}';
  }
  final root = playbackPreferencesCoerceRoot(item['root']);
  final path = _normPath('${item['path'] ?? ''}');
  return 'path:$root:$path';
}

String _normPath(String rel) {
  var s = rel.replaceAll(r'\', '/').trim();
  while (s.startsWith('/')) {
    s = s.substring(1);
  }
  while (s.contains('//')) {
    s = s.replaceAll('//', '/');
  }
  return s;
}
