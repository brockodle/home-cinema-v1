import 'package:flutter/material.dart';

/// Horizontal wrap of metadata chips (genres, rating, runtime, dates).
class MetadataChipRow extends StatelessWidget {
  const MetadataChipRow({
    super.key,
    required this.labels,
    this.dense = false,
  });

  final List<String> labels;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final fontSize = dense ? 12.0 : 13.0;
    final vPad = dense ? 4.0 : 6.0;
    final hPad = dense ? 10.0 : 12.0;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final label in labels)
          Container(
            padding: EdgeInsets.symmetric(horizontal: hPad, vertical: vPad),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.35),
              ),
            ),
            child: Text(
              label,
              style: tt.labelMedium?.copyWith(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ) ??
                  TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
            ),
          ),
      ],
    );
  }
}
