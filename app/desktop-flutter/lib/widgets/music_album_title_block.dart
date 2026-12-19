import 'package:flutter/material.dart';

/// Album title with optional release year subhead beneath.
class MusicAlbumTitleBlock extends StatelessWidget {
  const MusicAlbumTitleBlock({
    super.key,
    required this.albumName,
    this.year,
    this.titleStyle,
    this.yearStyle,
    this.textAlign = TextAlign.start,
    this.titleMaxLines = 2,
  });

  final String albumName;
  final String? year;
  final TextStyle? titleStyle;
  final TextStyle? yearStyle;
  final TextAlign textAlign;
  final int titleMaxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final name = albumName.trim();
    if (name.isEmpty && (year == null || year!.isEmpty)) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: switch (textAlign) {
        TextAlign.center => CrossAxisAlignment.center,
        TextAlign.end => CrossAxisAlignment.end,
        _ => CrossAxisAlignment.start,
      },
      mainAxisSize: MainAxisSize.min,
      children: [
        if (name.isNotEmpty)
          Text(
            name,
            maxLines: titleMaxLines,
            overflow: TextOverflow.ellipsis,
            textAlign: textAlign,
            style: titleStyle ??
                theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
        if (year != null && year!.isNotEmpty) ...[
          if (name.isNotEmpty) const SizedBox(height: 2),
          Text(
            year!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: textAlign,
            style: yearStyle ??
                theme.textTheme.titleSmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
          ),
        ],
      ],
    );
  }
}
