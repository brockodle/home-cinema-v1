import 'dart:convert';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_movie_variants.dart';
import '../playback/playback_preferences.dart';

class MediaStreamEntry {
  const MediaStreamEntry({
    required this.index,
    this.codec,
    this.language,
    this.title,
    this.channels,
    this.width,
    this.height,
    this.defaultTrack = false,
    this.forced = false,
    this.hearingImpaired = false,
  });

  final int index;
  final String? codec;
  final String? language;
  final String? title;
  final int? channels;
  final int? width;
  final int? height;
  final bool defaultTrack;
  final bool forced;
  final bool hearingImpaired;

  factory MediaStreamEntry.fromJson(Map<String, dynamic> j) {
    int? ch;
    final c = j['channels'];
    if (c is num) ch = c.toInt();
    int? w;
    int? h;
    final wr = j['width'];
    final hr = j['height'];
    if (wr is num && wr > 0) w = wr.toInt();
    if (hr is num && hr > 0) h = hr.toInt();
    return MediaStreamEntry(
      index: (j['index'] as num?)?.toInt() ?? -1,
      codec: j['codec']?.toString(),
      language: j['language']?.toString(),
      title: j['title']?.toString(),
      channels: ch,
      width: w,
      height: h,
      defaultTrack: j['default'] == true,
      forced: j['forced'] == true,
      hearingImpaired: j['hearingImpaired'] == true,
    );
  }

  String displayLabel({required String fallback}) {
    final parts = <String>[];
    final lang = language?.trim();
    if (lang != null && lang.isNotEmpty) parts.add(lang);
    final t = title?.trim();
    if (t != null && t.isNotEmpty) parts.add(t);
    final c = codec?.trim();
    if (c != null && c.isNotEmpty) parts.add(c);
    if (channels != null && channels! > 0) parts.add('${channels}ch');
    if (defaultTrack) parts.add('default');
    if (forced) parts.add('forced');
    if (hearingImpaired) parts.add('SDH');
    if (parts.isEmpty) return fallback;
    return parts.join(' · ');
  }
}

class SiblingSubtitleEntry {
  const SiblingSubtitleEntry({
    required this.path,
    required this.name,
    this.language,
  });

  final String path;
  final String name;
  final String? language;

  factory SiblingSubtitleEntry.fromJson(Map<String, dynamic> j) {
    return SiblingSubtitleEntry(
      path: '${j['path'] ?? ''}'.trim(),
      name: '${j['name'] ?? ''}'.trim(),
      language: j['language']?.toString(),
    );
  }

  String displayLabel() {
    final lang = language?.trim();
    if (lang != null && lang.isNotEmpty) return '$name · $lang';
    return name.isNotEmpty ? name : path;
  }
}

class MediaStreamFormatInfo {
  const MediaStreamFormatInfo({
    this.bitRate,
    this.durationSec,
    this.size,
    this.formatName,
  });

  final int? bitRate;
  final double? durationSec;
  final int? size;
  final String? formatName;

  factory MediaStreamFormatInfo.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const MediaStreamFormatInfo();
    int? bitRate;
    final br = j['bitRate'];
    if (br is num && br > 0) bitRate = br.toInt();
    double? durationSec;
    final d = j['durationSec'];
    if (d is num && d > 0) durationSec = d.toDouble();
    int? size;
    final s = j['size'];
    if (s is num && s > 0) size = s.toInt();
    final formatName = '${j['formatName'] ?? ''}'.trim();
    return MediaStreamFormatInfo(
      bitRate: bitRate,
      durationSec: durationSec,
      size: size,
      formatName: formatName.isEmpty ? null : formatName,
    );
  }
}

class MediaStreamsSnapshot {
  const MediaStreamsSnapshot({
    this.video = const [],
    this.audio = const [],
    this.subtitles = const [],
    this.siblingSubtitles = const [],
    this.format = const MediaStreamFormatInfo(),
  });

  final List<MediaStreamEntry> video;
  final List<MediaStreamEntry> audio;
  final List<MediaStreamEntry> subtitles;
  final List<SiblingSubtitleEntry> siblingSubtitles;
  final MediaStreamFormatInfo format;

  bool get hasSiblingSubtitles => siblingSubtitles.isNotEmpty;

  factory MediaStreamsSnapshot.fromProbe(Map<String, dynamic> body) {
    final streams = body['streams'];
    final formatRaw = body['format'];
    final format = MediaStreamFormatInfo.fromJson(
      formatRaw is Map ? Map<String, dynamic>.from(formatRaw) : null,
    );
    if (streams is! Map) {
      return MediaStreamsSnapshot(
        siblingSubtitles: _parseSiblings(body['siblingSubtitles']),
        format: format,
      );
    }
    List<MediaStreamEntry> parseList(String key) {
      final raw = streams[key];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => MediaStreamEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.index >= 0)
          .toList();
    }

    return MediaStreamsSnapshot(
      video: parseList('video'),
      audio: parseList('audio'),
      subtitles: parseList('subtitles'),
      siblingSubtitles: _parseSiblings(body['siblingSubtitles']),
      format: format,
    );
  }

  static List<SiblingSubtitleEntry> _parseSiblings(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => SiblingSubtitleEntry.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.path.isNotEmpty)
        .toList();
  }
}

bool mediaStreamCodecIsBitmapSubtitle(String? codec) {
  if (codec == null) return false;
  final c = codec.toLowerCase();
  return c.contains('pgs') ||
      c.contains('hdmv') ||
      c.contains('dvd_subtitle') ||
      c == 'dvdsub' ||
      c.contains('dvb_subtitle');
}

/// Plex-style version / audio / subtitle picker for detail and player.
class PlaybackOptionsPanel extends StatelessWidget {
  const PlaybackOptionsPanel({
    super.key,
    required this.catalogRelativePath,
    required this.preferences,
    required this.onPreferencesChanged,
    this.variants = const [],
    this.streams,
    this.loadingStreams = false,
    this.streamsError,
    this.onDownloadSubtitles,
    this.subtitleDeliveryHint,
    this.dense = false,
  });

  final String catalogRelativePath;
  final PlaybackPreferences preferences;
  final ValueChanged<PlaybackPreferences> onPreferencesChanged;
  final List<Map<String, dynamic>> variants;
  final MediaStreamsSnapshot? streams;
  final bool loadingStreams;
  final String? streamsError;
  final VoidCallback? onDownloadSubtitles;
  final String? subtitleDeliveryHint;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final children = <Widget>[
      Text(
        'Playback',
        style: dense
            ? theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
                letterSpacing: 0.35,
                color: theme.colorScheme.onSurfaceVariant,
              )
            : theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      SizedBox(height: dense ? 6 : 8),
    ];

    if (variants.length > 1) {
      final selectedPath =
          preferences.effectiveRelativePath(catalogRelativePath);
      final variantPaths = variants
          .map((v) => '${v['path'] ?? ''}')
          .where((p) => p.isNotEmpty)
          .toList();
      children.addAll([
        Text('Version', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        DropdownButtonFormField<String>(
          isExpanded: true,
          value: variantPaths.contains(selectedPath) ? selectedPath : null,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          items: variants.map((v) {
            final path = '${v['path'] ?? ''}';
            return DropdownMenuItem<String>(
              value: path.isEmpty ? null : path,
              child: Text(movieVariantDisplayLabel(v)),
            );
          }).where((item) => item.value != null).toList(),
          onChanged: (path) {
            if (path == null || path.isEmpty) return;
            onPreferencesChanged(preferences.copyWith(relativePath: path));
          },
        ),
        const SizedBox(height: 8),
      ]);
    }

    if (loadingStreams) {
      children.addAll(const [
        SizedBox(height: 8),
        LinearProgressIndicator(),
        SizedBox(height: 8),
        Text('Reading embedded tracks…'),
      ]);
    } else if (streamsError != null) {
      children.addAll([
        const SizedBox(height: 8),
        Text(
          streamsError!,
          style: TextStyle(color: theme.colorScheme.error),
        ),
      ]);
    } else if (streams != null) {
      if (streams!.audio.isNotEmpty) {
        final audioIndices = streams!.audio.map((a) => a.index).toList();
        final selectedAudio = audioIndices.contains(preferences.audioStreamIndex)
            ? preferences.audioStreamIndex
            : audioIndices.first;
        children.addAll([
          Text('Audio', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          DropdownButtonFormField<int>(
            isExpanded: true,
            value: selectedAudio,
            decoration: InputDecoration(
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            items: streams!.audio
                .map(
                  (a) => DropdownMenuItem<int>(
                    value: a.index,
                    child: Text(a.displayLabel(fallback: 'Track ${a.index}')),
                  ),
                )
                .toList(),
            onChanged: (idx) {
              if (idx == null) return;
              onPreferencesChanged(
                preferences.copyWith(audioStreamIndex: idx),
              );
            },
          ),
          const SizedBox(height: 8),
        ]);
      }

      final subtitleGroupValue = preferences.subtitlesUseEmbedded
          ? preferences.subtitleStreamIndex
          : -1;
      final subtitleItems = <DropdownMenuItem<int>>[
        const DropdownMenuItem<int>(value: -1, child: Text('Off')),
        ...streams!.subtitles.map(
          (s) => DropdownMenuItem<int>(
            value: s.index,
            child: Text(s.displayLabel(fallback: 'Track ${s.index}')),
          ),
        ),
      ];
      final subtitleValues = subtitleItems.map((i) => i.value).whereType<int>().toList();
      final selectedSubtitle = subtitleValues.contains(subtitleGroupValue)
          ? subtitleGroupValue
          : -1;

      children.addAll([
        Text('Subtitles', style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        DropdownButtonFormField<int>(
          isExpanded: true,
          value: selectedSubtitle,
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          items: subtitleItems,
          onChanged: (idx) {
            if (idx == null) return;
            if (idx < 0) {
              onPreferencesChanged(
                preferences.copyWith(
                  subtitleDelivery: SubtitleDelivery.off,
                  clearSubtitleStreamIndex: true,
                ),
              );
            } else {
              onPreferencesChanged(
                preferences.copyWith(
                  subtitleDelivery: SubtitleDelivery.embedded,
                  subtitleStreamIndex: idx,
                ),
              );
            }
          },
        ),
        if (streams?.hasSiblingSubtitles == true) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () {
              onPreferencesChanged(
                preferences.copyWith(
                  subtitleDelivery: SubtitleDelivery.sibling,
                  clearSubtitleStreamIndex: true,
                ),
              );
            },
            icon: const Icon(Icons.attach_file, size: 18),
            label: Text(
              preferences.subtitlesUseSibling
                  ? 'Using sidecar .srt'
                  : 'Use sidecar .srt (${streams!.siblingSubtitles.length})',
            ),
          ),
        ],
        if (subtitleDeliveryHint != null &&
            subtitleDeliveryHint!.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            subtitleDeliveryHint!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (onDownloadSubtitles != null) ...[
          const Divider(),
          ListTile(
            dense: dense,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.download_outlined),
            title: const Text('Download subtitles…'),
            onTap: onDownloadSubtitles,
          ),
        ],
      ]);
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

Future<MediaStreamsSnapshot?> fetchMediaStreamsSnapshot(
  HomeCinemaClient client, {
  required int root,
  required String path,
}) async {
  try {
    final body = await client.libraryMediaStreams(root: root, path: path);
    return MediaStreamsSnapshot.fromProbe(body);
  } on HomeCinemaHttpException catch (e) {
    // 422 probe_failed may still include siblingSubtitles — keep those usable.
    if (e.statusCode == 422 || e.statusCode == 400) {
      try {
        final decoded = e.body.trim().isEmpty
            ? null
            : (jsonDecode(e.body) as Object?);
        if (decoded is Map) {
          return MediaStreamsSnapshot.fromProbe(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {
        /* fall through */
      }
    }
    if (e.statusCode == 503) {
      throw StateError('ffprobe not available on server');
    }
    rethrow;
  }
}

String? friendlyMediaStreamsError(Object e) {
  final s = e.toString();
  if (s.contains('ffprobe not available')) {
    return 'ffprobe is not available on the server (install ffmpeg).';
  }
  return null;
}
