import 'package:flutter/material.dart';

int? _readPositiveInt(dynamic v) {
  if (v is int) return v > 0 ? v : null;
  if (v is num) {
    final n = v.toInt();
    return n > 0 ? n : null;
  }
  return null;
}

/// Human-readable resolution tier from video height in pixels.
String? resolutionLabelFromHeight(int? height) {
  final h = height;
  if (h == null || h <= 0) return null;
  if (h <= 576) return '480p';
  if (h <= 720) return '720p';
  if (h <= 1080) return '1080p';
  if (h <= 1440) return '1440p';
  if (h <= 2160) return '4K';
  return '4K+';
}

int? _maxVideoHeight(Iterable<Map<String, dynamic>> rows) {
  int? best;
  for (final row in rows) {
    final h = _readPositiveInt(row['videoHeight']);
    if (h == null) continue;
    if (best == null || h > best) best = h;
  }
  return best;
}

/// Highest resolution among movie variants (merged browse rows).
String? resolutionLabelForMovieRow(Map<String, dynamic> row) {
  final variants = row['_movieVariants'];
  if (variants is List) {
    final maps = variants.whereType<Map<String, dynamic>>();
    final h = _maxVideoHeight(maps);
    if (h != null) return resolutionLabelFromHeight(h);
  }
  return resolutionLabelFromHeight(_readPositiveInt(row['videoHeight']));
}

/// Badge when every episode shares the same probed height (season hub posters).
String? uniformSeasonResolutionLabel(List<Map<String, dynamic>> episodes) {
  String? uniform;
  for (final ep in episodes) {
    final label = resolutionLabelFromHeight(_readPositiveInt(ep['videoHeight']));
    if (label == null) return null;
    if (uniform == null) {
      uniform = label;
    } else if (uniform != label) {
      return null;
    }
  }
  return uniform;
}

/// Small chip for poster top-left when [videoHeight] is known.
class VideoResolutionBadge extends StatelessWidget {
  const VideoResolutionBadge({
    super.key,
    required this.label,
    this.fontSize = 12,
  });

  final String label;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            color: Colors.white,
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            height: 1,
            letterSpacing: 0.15,
          ),
        ),
      ),
    );
  }
}

/// Top-left resolution badge on poster thumbnails.
class VideoResolutionThumbnailOverlay extends StatelessWidget {
  const VideoResolutionThumbnailOverlay({
    super.key,
    this.label,
    this.fontSize = 12,
  });

  final String? label;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final text = label?.trim();
    if (text == null || text.isEmpty) return const SizedBox.shrink();
    return Positioned(
      top: 7,
      left: 7,
      child: VideoResolutionBadge(label: text, fontSize: fontSize),
    );
  }
}
