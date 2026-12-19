import 'package:flutter/material.dart';

import '../catalog/library_sort_title.dart';

/// `MM:ss` from catalog `durationSec` (or `—` when unknown).
String formatCatalogDurationMmSs(Map<String, dynamic> item) {
  final raw = item['durationSec'];
  double? sec;
  if (raw is num) {
    sec = raw.toDouble();
  } else {
    sec = double.tryParse('$raw');
  }
  if (sec == null || !sec.isFinite || sec <= 0) return '—';
  final total = sec.round();
  final m = total ~/ 60;
  final s = total % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

String catalogTrackTitle(Map<String, dynamic> item) {
  final t = item['title'];
  if (t is String && t.trim().isNotEmpty) return t.trim();
  final f = item['fileName'];
  if (f is String && f.trim().isNotEmpty) {
    final raw = f.trim();
    // Best-effort: strip extension and common leading track number prefixes.
    var stem = raw.replaceAll(RegExp(r'\.[^.]{1,8}$'), '');
    stem = stem.replaceAll(RegExp(r'^\s*\d{1,3}\s*[-–—.)_: ]\s*'), '');
    stem = stem.replaceAll(RegExp(r'^\s*\d{1,3}\s+'), '');
    stem = stem.replaceAll(RegExp(r'[._]+'), ' ').trim();
    return stem.isNotEmpty ? stem : raw;
  }
  return '?';
}

String catalogTrackNumberCell(Map<String, dynamic> item) {
  final v = catalogMusicTrackSortKey(item);
  if (v != null && v > 0) return '$v';
  return '—';
}

/// Column header for a compact track listing (# · title · length).
Widget musicTrackTableHeader(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  final label = Theme.of(context).textTheme.labelSmall?.copyWith(
        color: cs.onSurfaceVariant,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      );
  return Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
    child: Row(
      children: [
        SizedBox(
          width: 36,
          child: Text('#', textAlign: TextAlign.right, style: label),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text('Title', style: label)),
        SizedBox(
          width: 52,
          child: Text('Length', textAlign: TextAlign.right, style: label),
        ),
      ],
    ),
  );
}

class MusicTrackTableRow extends StatelessWidget {
  const MusicTrackTableRow({
    super.key,
    required this.track,
    this.subtitle,
    this.onTap,
    this.onSecondaryTapUp,
    this.trailing,
    this.isPlaying = false,
    this.isErrored = false,
    this.onRemoveErrored,
  });

  final Map<String, dynamic> track;
  final String? subtitle;
  final VoidCallback? onTap;
  final void Function(TapUpDetails details)? onSecondaryTapUp;
  final Widget? trailing;
  final bool isPlaying;
  final bool isErrored;
  final VoidCallback? onRemoveErrored;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final title = catalogTrackTitle(track);
    final numCell = catalogTrackNumberCell(track);
    final len = formatCatalogDurationMmSs(track);
    final accent = isPlaying ? cs.primary : null;
    final titleStyle = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: isPlaying ? FontWeight.w700 : FontWeight.w500,
      color: isErrored
          ? cs.onSurface.withValues(alpha: 0.45)
          : accent,
      decoration: isErrored ? TextDecoration.lineThrough : null,
    );

    Widget? effectiveTrailing = trailing;
    if (isErrored && onRemoveErrored != null) {
      effectiveTrailing = IconButton(
        tooltip: 'Remove from library',
        onPressed: onRemoveErrored,
        style: IconButton.styleFrom(
          backgroundColor: cs.error,
          foregroundColor: cs.onError,
          minimumSize: const Size(32, 32),
          padding: const EdgeInsets.all(4),
        ),
        icon: const Icon(Icons.close, size: 18),
      );
    }

    Widget row = InkWell(
      onTap: isErrored ? null : onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 36,
              child: Text(
                numCell,
                textAlign: TextAlign.right,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: accent ?? cs.onSurfaceVariant,
                  fontWeight: isPlaying ? FontWeight.w700 : null,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle,
                  ),
                  if (subtitle != null && subtitle!.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(
              width: 52,
              child: Text(
                len,
                textAlign: TextAlign.right,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (effectiveTrailing != null) ...[
              const SizedBox(width: 8),
              effectiveTrailing,
            ],
          ],
        ),
      ),
    );
    final secondary = onSecondaryTapUp;
    if (secondary != null) {
      row = GestureDetector(
        onSecondaryTapUp: secondary,
        behavior: HitTestBehavior.deferToChild,
        child: row,
      );
    }
    if (isPlaying) {
      row = DecoratedBox(
        decoration: BoxDecoration(
          color: cs.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: row,
      );
    } else if (isErrored) {
      row = DecoratedBox(
        decoration: BoxDecoration(
          color: cs.errorContainer.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(8),
        ),
        child: row,
      );
    }
    return row;
  }
}
